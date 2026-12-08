# frozen_string_literal: true

require 'spec_helper'

RSpec.describe DependencyManagement::SecurityUpdate::UpdateService, feature_category: :dependency_management do
  include ProjectForksHelper

  let_it_be(:organization) { create(:organization) }
  let_it_be(:project) { create(:project, :small_repo, organization: organization) }

  let(:vulnerability) do
    create(:vulnerability, :with_finding, :detected, project: project, report_type: :dependency_scanning)
  end

  let(:sbom_occurrence) do
    create(:sbom_occurrence,
      project: project,
      package_manager: 'bundler',
      input_file_path: 'Gemfile',
      component_name: 'rails'
    ).tap do |occurrence|
      occurrence.component_version.update!(version: '6.0.0')
    end
  end

  let(:security_update) do
    DependencyManagement::SecurityUpdate::Request.new(
      sbom_occurrence: sbom_occurrence,
      vulnerability: vulnerability,
      target_ref: project.default_branch
    )
  end

  let(:service) { described_class.new(project: project) }

  # Convenience helpers to avoid repeating the same pipeline/build/vars chain
  def pipeline_from(response)
    response.payload[:pipeline]
  end

  def build_from(response)
    pipeline_from(response).builds.first
  end

  def variables_from(response)
    build_from(response).variables
  end

  def variable_value(response, key)
    variables_from(response).find { |v| v.key == key }&.value
  end

  before do
    stub_ee_application_setting(
      allow_top_level_group_owners_to_create_service_accounts: true
    )
  end

  describe '#execute' do
    subject(:execute) { service.execute(security_update) }

    context 'when project cannot store security reports' do
      before do
        allow(project).to receive(:can_store_security_reports?).and_return(false)
      end

      it 'returns an error response' do
        expect(execute).to be_error
        expect(execute.message).to eq('Automated dependency security updates not enabled')
      end
    end

    context 'when security_update is nil' do
      let(:security_update) { nil }

      before do
        allow(project).to receive(:can_store_security_reports?).and_return(true)
      end

      it 'returns an error response' do
        expect(execute).to be_error
        expect(execute.message).to eq('Security Update Request not found')
      end
    end

    context 'when project can store security reports' do
      let(:branch) { 'dependency-management/rails-6.x' }

      before do
        allow(project).to receive(:can_store_security_reports?).and_return(true)
      end

      it 'creates a pipeline using the dependency management service account' do
        response = execute

        expect(response).to be_success
        expect(pipeline_from(response)).to be_a(Ci::Pipeline)
        expect(pipeline_from(response).user).to be_service_account
      end

      it 'sets the correct pipeline attributes' do
        pipeline = pipeline_from(execute)

        expect(pipeline.project).to eq(project)
        expect(pipeline.source).to eq('dependency_management_security_update')
      end

      it 'runs the workload on a hidden workload ref at the target branch' do
        pipeline = pipeline_from(execute)

        expect(Ci::Workloads::Workload.workload_ref?(pipeline.workload.branch_name)).to be(true)
        expect(pipeline.sha).to eq(project.repository.commit(project.default_branch).sha)
      end

      context 'when the remediation branch does not exist' do
        before do
          project.repository.delete_branch(branch) if project.repository.branch_exists?(branch)
        end

        it 'does not create it before the workload' do
          expect { execute }.not_to change { project.repository.branch_exists?(branch) }
        end
      end

      context 'when the remediation branch has moved past the target' do
        before do
          project.repository.delete_branch(branch) if project.repository.branch_exists?(branch)
          project.repository.create_branch(branch, project.default_branch)
          project.repository.create_file(project.creator, 'NOTE.md', 'note', message: 'note', branch_name: branch)
        end

        after do
          project.repository.delete_branch(branch)
        end

        it 'does not reset it before the workload' do
          expect { execute }.not_to change { project.repository.commit(branch).sha }
        end
      end

      describe 'logging the workload' do
        it 'logs the pipeline and hidden ref of the workload it started' do
          allow(Gitlab::AppLogger).to receive(:info)

          pipeline = pipeline_from(execute)

          expect(Gitlab::AppLogger).to have_received(:info).with(hash_including(
            'message' => 'DependencyManagement: started an auto-remediation workload',
            Labkit::Fields::GL_PROJECT_ID => project.id,
            'source_branch' => branch,
            Labkit::Fields::GL_PIPELINE_ID => pipeline.id,
            'workload_ref' => pipeline.ref
          ))
          expect(pipeline.ref).to start_with('refs/workloads/')
        end

        context 'when the workload pipeline cannot be created' do
          before do
            allow_next_instance_of(Ci::Workloads::RunWorkloadService) do |instance|
              allow(instance).to receive(:execute)
                .and_return(ServiceResponse.error(message: 'Error in creating workload: boom'))
            end
          end

          it 'logs why' do
            allow(Gitlab::AppLogger).to receive(:error)

            execute

            expect(Gitlab::AppLogger).to have_received(:error).with(hash_including(
              'message' => 'DependencyManagement: failed to start an auto-remediation workload',
              Labkit::Fields::GL_PROJECT_ID => project.id,
              'source_branch' => branch,
              Labkit::Fields::ERROR_MESSAGE => 'Error in creating workload: boom'
            ))
          end
        end

        context 'when the hidden ref cannot be created' do
          before do
            allow_next_instance_of(Ci::Workloads::WorkloadBranchService) do |instance|
              allow(instance).to receive(:execute)
                .and_return(ServiceResponse.error(message: 'Failed to create workload ref'))
            end
          end

          it 'logs why, although the workload was never requested' do
            allow(Gitlab::AppLogger).to receive(:error)

            execute

            expect(Gitlab::AppLogger).to have_received(:error).with(hash_including(
              'message' => 'DependencyManagement: failed to start an auto-remediation workload',
              Labkit::Fields::ERROR_MESSAGE => 'Failed to create workload ref'
            ))
          end
        end
      end

      it 'creates a build with the orchestrator image' do
        expect(build_from(execute).image.name).to eq(
          'registry.gitlab.com/security-products/dependency-management/orchestrator:0'
        )
      end

      it 'sets commands to write job file and invoke the orchestrator' do
        script = build_from(execute).options[:script]

        expect(script).to include(a_string_matching(%r{echo .* > /tmp/dependency-update-job\.json}))
        expect(script).to include(
          'dependency-management-orchestrator update --job-file /tmp/dependency-update-job.json'
        )
      end

      it 'exposes output.json as an artifact' do
        artifacts = build_from(execute).options[:artifacts]

        expect(artifacts).to eq({ paths: ['output.json'] })
      end

      it 'creates an untagged build' do
        expect(build_from(execute).tag_list).to be_empty
      end

      it 'sets the expected environment variables' do
        vars = variables_from(execute)
        key_value_pairs = vars.pluck(:key, :value).to_h

        expect(key_value_pairs).to include(
          'DEPENDENCY_MANAGEMENT_PROJECT_PATH' => project.full_path,
          'DEPENDENCY_MANAGEMENT_TARGET_REF' => project.default_branch,
          'DEPENDENCY_MANAGEMENT_SOURCE_REF' => 'dependency-management/rails-6.x',
          'DEPENDENCY_MANAGEMENT_VULNERABILITY_ID' => vulnerability.id.to_s,
          'DEPENDENCY_MANAGEMENT_SBOM_OCCURRENCE_ID' => sbom_occurrence.id.to_s,
          'DOCKER_HOST' => 'tcp://docker:2376',
          'DOCKER_TLS_CERTDIR' => '/certs',
          'DEPENDENCY_MANAGEMENT_PROXY_ENABLED' => 'true',
          'GIT_DEPTH' => '1'
        )
      end

      where(:default_git_depth) { [nil, 50] }

      with_them do
        let(:project) do
          create(:project, :small_repo, organization: organization).tap do |project|
            project.update!(ci_default_git_depth: default_git_depth)
          end
        end

        it 'fetches only the workload commit, one commit deep', :aggregate_failures do
          build = build_from(execute)
          presenter = Ci::BuildRunnerPresenter.new(build)

          expect(presenter.git_depth).to eq(1)
          expect(presenter.refspecs).to eq(["+#{build.sha}:#{build.pipeline.persistent_ref.path}"])
        end
      end

      it 'uses JobBuilder to generate the job configuration' do
        job_builder = instance_double(DependencyManagement::SecurityUpdate::JobBuilder, to_json: '{}')

        expect(DependencyManagement::SecurityUpdate::JobBuilder)
          .to receive(:new)
          .with(request: security_update, project: project, auto_remediation_configuration: {}, credentials: [])
          .and_return(job_builder)

        execute
      end

      context 'when a remediation profile is configured for the project' do
        let_it_be_with_reload(:profile) do
          create(:security_scan_profile, :dependency_scanning_post_processing,
            namespace: project.namespace,
            projects: [project])
        end

        let_it_be_with_reload(:trigger) do
          create(:security_scan_profile_trigger, scan_profile: profile, trigger_type: :sbom_ingested,
            configuration_values: { auto_remediation: { cooldown: 3, upgrade_policy: 'patch' } })
        end

        before do
          stub_licensed_features(security_scan_profiles: true)
        end

        it 'passes the auto remediation configuration to JobBuilder' do
          job_builder = instance_double(DependencyManagement::SecurityUpdate::JobBuilder, to_json: '{}')

          expect(DependencyManagement::SecurityUpdate::JobBuilder)
            .to receive(:new)
            .with(
              request: security_update,
              project: project,
              auto_remediation_configuration: {
                cooldown: 3,
                severity_level: 'high',
                upgrade_policy: 'patch',
                open_merge_requests_limit: 30,
                runner_tags: [],
                batch_updates: false,
                max_updates_per_batch: 10
              },
              credentials: []
            )
            .and_return(job_builder)

          execute
        end

        it 'creates an untagged build' do
          expect(build_from(execute).tag_list).to be_empty
        end

        context 'when the profile sets runner tags' do
          before do
            trigger.configuration.update!(configuration: { auto_remediation: { runner_tags: %w[docker linux] } })
          end

          it 'creates a build with those tags' do
            expect(build_from(execute).tag_list).to match_array(%w[docker linux])
          end
        end
      end

      context 'with a repository config file' do
        let(:config_yaml) do
          <<~YAML
            registries:
              gitlab-npm:
                kind: npm
                url: "https://npm.example.com/"
                password: "${DS_AUTO_REMEDIATION_NPM_TOKEN}"
          YAML
        end

        def job_from(response)
          Gitlab::Json::SafeParser.parse(Shellwords.split(build_from(response).options[:script].first)[1])
        end

        before do
          allow(project.repository).to receive(:blob_at).and_call_original
          allow(project.repository).to receive(:blob_at)
            .with("refs/heads/#{project.repository.root_ref}", DependencyManagement::SecurityUpdate::RepositoryConfig::CONFIG_PATH,
              limit: DependencyManagement::SecurityUpdate::RepositoryConfig::MAX_FILE_SIZE)
            .and_return(instance_double(Gitlab::Git::Blob, size: config_yaml.bytesize, data: config_yaml))
        end

        it 'exposes the referenced variables to the workload' do
          workload = pipeline_from(execute).workload

          expect(workload.included_ci_variable_names).to eq(%w[DS_AUTO_REMEDIATION_NPM_TOKEN])
        end

        it 'writes the credentials into the job file with the placeholder unresolved' do
          expect(job_from(execute)['credentials']).to eq([{
            'type' => 'npm_registry',
            'registry' => 'npm.example.com/',
            'token' => '${DS_AUTO_REMEDIATION_NPM_TOKEN}'
          }])
        end

        context 'when the file is invalid' do
          let(:config_yaml) do
            <<~YAML
              registries:
                gitlab-npm:
                  kind: npm
                  url: "https://npm.example.com/"
                  password: "${PRODUCTION_DEPLOY_TOKEN}"
            YAML
          end

          it 'returns an error without running the update' do
            security_update

            expect { execute }.not_to change { Ci::Workloads::Workload.count }

            expect(execute).to be_error
            expect(execute.message).to include('prefixed with `DS_AUTO_REMEDIATION_`')
            expect(execute.reason).to eq(:invalid_repository_config)
          end

          it 'logs the reason' do
            allow(Gitlab::AppLogger).to receive(:error)

            expect(Gitlab::AppLogger).to receive(:error).with(
              hash_including(
                'message' => 'DependencyManagement: invalid auto-remediation repository config',
                Labkit::Fields::ERROR_MESSAGE => a_string_including('prefixed with `DS_AUTO_REMEDIATION_`'),
                Labkit::Fields::GL_PROJECT_ID => project.id
              )
            )

            expect(execute).to be_error
          end

          it 'logs once per request across remediations', :request_store do
            expect(Gitlab::AppLogger).to receive(:error).once

            2.times { expect(described_class.new(project: project).execute(security_update)).to be_error }
          end

          it 'does not touch the source branch' do
            expect(project.repository).not_to receive(:add_branch)
            expect(project.repository).not_to receive(:update_branch)

            expect(execute).to be_error
          end
        end

        context 'when the dependency_management_registry_credentials flag is disabled' do
          before do
            stub_feature_flags(dependency_management_registry_credentials: false)
          end

          it 'does not read the file' do
            expect(DependencyManagement::SecurityUpdate::RepositoryConfig).not_to receive(:new)

            expect(execute).to be_success
          end

          it 'exposes no variables and writes no credentials' do
            response = execute

            expect(pipeline_from(response).workload.included_ci_variable_names).to be_empty
            expect(job_from(response)).not_to have_key('credentials')
          end

          it 'leaves the proxy off' do
            expect(variables_from(execute).pluck(:key)).not_to include('DEPENDENCY_MANAGEMENT_PROXY_ENABLED')
          end

          context 'when the file is invalid' do
            let(:config_yaml) { "registries: []\n" }

            it 'runs the update as before' do
              expect(execute).to be_success
            end
          end
        end
      end

      context 'when workload service fails' do
        # Its own repository: deleting a ref in the shared one sometimes did not take while other examples wrote to it.
        let_it_be(:project) { create(:project, :small_repo, organization: organization) }

        before do
          allow_next_instance_of(Ci::Workloads::RunWorkloadService) do |workload_service|
            allow(workload_service).to receive(:execute)
              .and_return(ServiceResponse.error(message: 'Workload creation failed'))
          end
        end

        it 'returns an error response' do
          expect(execute).to be_error
          expect(execute.message).to eq('Workload creation failed')
        end

        it 'does not leave the hidden workload ref behind' do
          expect { execute }.not_to change { project.repository.raw_repository.list_refs(['refs/workloads/']).size }
        end

        context 'when deleting the ref fails' do
          before do
            allow(project.repository).to receive(:delete_refs).and_raise(Gitlab::Git::CommandError, 'boom')
          end

          it 'tracks the error and still returns the workload error' do
            expect(Gitlab::ErrorTracking).to receive(:track_exception)
              .with(an_instance_of(Gitlab::Git::CommandError), hash_including(project_id: project.id))

            expect(execute.message).to eq('Workload creation failed')
          end
        end
      end

      context 'when starting the workload raises' do
        # Its own repository: deleting a ref in the shared one sometimes did not take while other examples wrote to it.
        let_it_be(:project) { create(:project, :small_repo, organization: organization) }

        before do
          allow_next_instance_of(Ci::Workloads::RunWorkloadService) do |workload_service|
            allow(workload_service).to receive(:execute).and_raise(Gitlab::Git::CommandError, 'boom')
          end
        end

        it 'deletes the hidden ref and re-raises' do
          refs = -> { project.repository.raw_repository.list_refs(['refs/workloads/']).size }

          expect { expect { execute }.to raise_error(Gitlab::Git::CommandError) }.not_to change { refs.call }
        end
      end

      context 'when creating the hidden ref raises' do
        before do
          allow_next_instance_of(Ci::Workloads::WorkloadBranchService) do |branch_service|
            allow(branch_service).to receive(:execute).and_raise(Gitlab::Git::CommandError, 'boom')
          end
        end

        it 're-raises without trying to delete a ref' do
          expect(project.repository).not_to receive(:delete_refs)

          expect { execute }.to raise_error(Gitlab::Git::CommandError)
        end
      end

      context 'when the service account cannot force-update the remediation branch' do
        let_it_be_with_reload(:project) { create(:project, :small_repo, organization: organization) }

        before do
          stub_licensed_features(protected_refs_for_users: true)
          project.repository.add_branch(project.creator, branch, project.default_branch)
          # Granted by name, as the provisioned Guest is refused by any role-based rule before the force-push check.
          service_account = DependencyManagement::ProvisionServiceAccountService.new(project: project)
            .execute.payload.fetch(:user)
          create(:protected_branch, project: project, name: branch, authorize_user_to_push: service_account,
            allow_force_push: false)
        end

        after do
          project.repository.delete_branch(branch) if project.repository.branch_exists?(branch)
        end

        it 'skips without a workload or a failure log', :aggregate_failures do
          allow(Gitlab::AppLogger).to receive(:error)
          expect(Ci::Workloads::RunWorkloadService).not_to receive(:new)
          expect(Gitlab::AppLogger).not_to receive(:error)
            .with(hash_including('message' => 'DependencyManagement: failed to start an auto-remediation workload'))

          expect(described_class.skipped?(execute)).to be(true)
          expect(execute.reason).to eq(:branch_not_writable)
        end

        it 'posts no note on its open merge request, because a revert does not release this skip' do
          create(:merge_request, source_project: project, source_branch: branch, target_branch: project.default_branch)

          expect(DependencyManagement::SecurityUpdate::PausedRefreshNote).not_to receive(:post_once)

          execute
        end
      end

      context 'when the remediation branch has changes the service account did not write' do
        let_it_be_with_reload(:project) { create(:project, :small_repo, organization: organization) }
        let_it_be(:maintainer) { create(:user, maintainer_of: project) }

        # The same account UpdateService resolves, so bot commits are classified correctly.
        let(:service_account) do
          DependencyManagement::ProvisionServiceAccountService.new(project: project).execute.payload.fetch(:user)
        end

        let!(:original_head) { project.repository.commit(project.default_branch).sha }
        let!(:open_merge_request) do
          create(:merge_request, source_project: project, source_branch: branch, target_branch: project.default_branch)
        end

        def bot_commit_on_branch
          project.repository.create_file(service_account, 'Gemfile.lock', 'bumped', message: 'Update rails',
            branch_name: branch)
        end

        def human_commit_on_branch
          project.repository.create_file(maintainer, 'NOTE.md', 'x', message: 'human edit', branch_name: branch)
        end

        before do
          project.repository.add_branch(service_account, branch, project.default_branch)
        end

        after do
          project.repository.delete_branch(branch) if project.repository.branch_exists?(branch)

          head = project.repository.commit(project.default_branch).sha
          unless head == original_head
            project.repository.update_branch(project.default_branch, user: maintainer, newrev: original_head,
              oldrev: head)
          end
        end

        context 'when a person committed to the branch' do
          before do
            human_commit_on_branch
          end

          it 'skips before creating a workload, and says why', :aggregate_failures do
            expect(Ci::Workloads::RunWorkloadService).not_to receive(:new)

            response = execute

            expect(described_class.skipped?(response)).to be(true)
            expect(response.reason).to eq(:human_owned)
            expect(response.message).to eq(s_(
              'DependencyManagement|The service account cannot update the remediation branch because the branch ' \
                'has changes the service account did not write.'
            ))
          end

          it 'logs the skip at info' do
            allow(Gitlab::AppLogger).to receive(:info)
            expect(Gitlab::AppLogger).to receive(:info).with(hash_including(
              'skip_reason' => :human_owned, Labkit::Fields::GL_PROJECT_ID => project.id, 'source_branch' => branch
            ))

            execute
          end

          it 'explains the pause on the merge request once' do
            2.times { described_class.new(project: project).execute(security_update) }

            marker = DependencyManagement::SecurityUpdate::PausedRefreshNote.marker(:human_owned)
            notes = open_merge_request.notes.authored_by(service_account)
            expect(notes.count { |note| note.note.include?(marker) }).to eq(1)
          end

          context 'when an older merge request from a fork uses the same branch name' do
            let(:fork_merge_request) do
              namespace = create(:group, organization: organization, owners: maintainer)
              fork = fork_project(project, maintainer, repository: true, namespace: namespace)

              create(:merge_request, source_project: fork, source_branch: branch, target_project: project,
                target_branch: project.default_branch)
            end

            let!(:open_merge_request) do
              fork_merge_request
              create(:merge_request, source_project: project, source_branch: branch,
                target_branch: project.default_branch)
            end

            it 'explains the pause on the project merge request only', :aggregate_failures do
              execute

              expect(open_merge_request.notes.authored_by(service_account).count).to eq(1)
              expect(fork_merge_request.notes.authored_by(service_account)).to be_empty
            end
          end

          context 'when the merge request is closed' do
            before do
              open_merge_request.close!
            end

            it 'still proposes the update' do
              expect(execute).to be_success
            end
          end

          context 'when the dependency_management_refresh_guard flag is disabled' do
            before do
              stub_feature_flags(dependency_management_refresh_guard: false)
            end

            it 'still proposes the update' do
              expect(execute).to be_success
            end
          end
        end

        context 'when only the default branch has commits from other authors' do
          before do
            project.repository.create_file(maintainer, 'MAIN.md', 'x', message: 'human on main',
              branch_name: project.default_branch)
            project.repository.update_branch(branch, user: service_account,
              newrev: project.repository.commit(project.default_branch).sha,
              oldrev: project.repository.commit(branch).sha)
            bot_commit_on_branch
          end

          it 'proposes the update' do
            expect(execute).to be_success
          end
        end

        context 'when a person committed to a branch the service account cannot force-update' do
          before do
            stub_licensed_features(protected_refs_for_users: true)
            create(:protected_branch, project: project, name: branch, authorize_user_to_push: service_account,
              allow_force_push: false)
            human_commit_on_branch
          end

          it 'reports the branch as not writable, as that check comes first' do
            expect(execute.reason).to eq(:branch_not_writable)
          end
        end

        context 'when a person merged the default branch into the remediation branch' do
          before do
            bot_commit_on_branch
            # Records the bot's version, as the merge request would have after the bot's refresh.
            MergeRequest.find(open_merge_request.id).reload_diff(service_account)
            project.repository.create_file(maintainer, 'MAIN.md', 'x', message: 'move main',
              branch_name: project.default_branch)
            project.repository.merge_to_branch(maintainer,
              source_sha: project.repository.commit(project.default_branch).sha,
              target_branch: branch, message: 'Merge main')
          end

          # The whole diff since the new merge base is still only the bot's change, so a refresh loses nothing.
          it 'refreshes, because the merge adds nothing of the person to the diff' do
            expect(execute).to be_success
          end
        end

        context 'when the merge request closes before the pause is explained' do
          before do
            allow(DependencyManagement::SecurityUpdate::BranchOwnership).to receive_messages(
              writable?: true, hold_reason: :human_owned
            )
            open_merge_request.close!
          end

          it 'skips without posting a note' do
            expect(DependencyManagement::SecurityUpdate::PausedRefreshNote).not_to receive(:post_once)

            expect(execute.reason).to eq(:human_owned)
          end
        end

        context 'when the target branch of the merge request does not exist' do
          # Only the service account has committed, so nothing but the missing target holds the branch.
          before do
            bot_commit_on_branch
            open_merge_request.update_column(:target_branch, 'missing-target')
          end

          it 'skips, because the history of the branch cannot be checked' do
            expect(Ci::Workloads::RunWorkloadService).not_to receive(:new)

            expect(execute).to have_attributes(reason: :history_unchecked,
              message: s_('DependencyManagement|The service account cannot update the remediation branch because it ' \
                'cannot check the branch history.'))
          end

          it 'explains the pause on the merge request for this reason' do
            expect(DependencyManagement::SecurityUpdate::PausedRefreshNote).to receive(:post_once)
              .with(merge_request: open_merge_request, author: service_account, reason: :history_unchecked)

            execute
          end
        end
      end

      context 'when the hidden workload ref cannot be created' do
        before do
          allow_next_instance_of(Ci::Workloads::WorkloadBranchService) do |branch_service|
            allow(branch_service).to receive(:execute).and_return(ServiceResponse.error(message: 'Ref creation failed'))
          end
        end

        it 'returns the error without running a workload' do
          expect(Ci::Workloads::RunWorkloadService).not_to receive(:new)

          expect(execute).to be_error
          expect(execute.message).to eq('Ref creation failed')
        end
      end

      context 'when the service account cannot create merge requests' do
        let_it_be(:project) { create(:project, :small_repo, :merge_requests_private, organization: organization) }

        let(:members_only_message) do
          s_('DependencyManagement|The service account cannot create merge requests because merge requests ' \
            'are set to Only Project Members. Grant the service account the Reporter role.')
        end

        def add_service_account(role)
          create(:service_account,
            provisioned_by_project: project,
            organization: project.organization,
            name: DependencyManagement::ProvisionServiceAccountService::SERVICE_ACCOUNT_NAME
          ).tap { |account| project.add_member(account, role) }
        end

        context 'with an existing Guest account' do
          before do
            add_service_account(:guest)
          end

          it 'refuses before any branch write or workload' do
            expect(project.repository).not_to receive(:update_branch)
            expect(project.repository).not_to receive(:add_branch)
            expect(Ci::Workloads::WorkloadBranchService).not_to receive(:new)
            expect(Ci::Workloads::RunWorkloadService).not_to receive(:new)

            expect(execute).to be_error
            expect(execute.message).to eq(members_only_message)
            expect(execute.reason).to eq(:merge_requests_private)
          end

          it 'logs the reason' do
            allow(Gitlab::AppLogger).to receive(:info)

            execute

            expect(Gitlab::AppLogger).to have_received(:info).with(hash_including(
              'message' => 'DependencyManagement: service account cannot create merge requests',
              Labkit::Fields::CLASS_NAME => described_class.name,
              Labkit::Fields::GL_PROJECT_ID => project.id,
              'denial_reason' => 'merge_requests_private'
            ))
          end
        end

        context 'when no service account exists yet', :request_store do
          it 'provisions the account, then refuses before any workload' do
            expect(Ci::Workloads::RunWorkloadService).not_to receive(:new)

            expect(execute.message).to eq(members_only_message)
            expect(execute.reason).to eq(:merge_requests_private)
            expect(project.reload.dependency_management_service_account).to be_present
          end
        end

        context 'when the service account has the Reporter role' do
          before do
            add_service_account(:reporter)
          end

          it 'starts the workload' do
            expect(execute).to be_success
          end
        end

        context 'when the project has merge requests disabled' do
          let_it_be(:project) { create(:project, :small_repo, :merge_requests_disabled, organization: organization) }

          before do
            add_service_account(:guest)
          end

          it 'names the disabled merge requests feature' do
            expect(execute.reason).to eq(:merge_requests_disabled)
            expect(execute.message).to eq(
              s_('DependencyManagement|The service account cannot create merge requests because merge requests ' \
                'are turned off for this project.')
            )
          end
        end

        context 'when the project has its repository disabled' do
          let_it_be(:project) { create(:project, :small_repo, :repository_disabled, organization: organization) }

          before do
            add_service_account(:guest)
          end

          it 'names the disabled repository' do
            expect(execute.reason).to eq(:repository_disabled)
            expect(execute.message).to eq(
              s_('DependencyManagement|The service account cannot create merge requests because the repository ' \
                'is turned off for this project.')
            )
          end
        end

        context 'when merge requests are enabled but the project is archived' do
          let_it_be(:project) { create(:project, :small_repo, :archived, organization: organization) }

          before do
            add_service_account(:guest)
          end

          it 'reports a plain access denial' do
            expect(execute.reason).to eq(:access_denied)
            expect(execute.message).to eq(
              s_('DependencyManagement|The service account cannot create merge requests in this project. The ' \
                'project might be archived or in a read-only namespace, or the account was removed from the project.')
            )
          end
        end

        context 'when the project is archived and its merge requests are members only' do
          let_it_be(:project) do
            create(:project, :small_repo, :merge_requests_private, :archived, organization: organization)
          end

          before do
            add_service_account(:guest)
          end

          it 'does not blame the members-only setting, which the Reporter role would not fix' do
            expect(execute.reason).to eq(:access_denied)
          end
        end

        context 'when the service account is no longer a member' do
          before do
            add_service_account(:guest).then { |account| project.members.find_by!(user_id: account.id).destroy! }
          end

          it 'does not blame the members-only setting' do
            expect(execute.reason).to eq(:access_denied)
          end
        end

        context 'when the namespace is read-only and its merge requests are members only' do
          before do
            add_service_account(:guest)
            allow(project.root_namespace).to receive(:read_only?).and_return(true)
          end

          it 'does not blame the members-only setting, which the Reporter role would not fix' do
            expect(execute.reason).to eq(:access_denied)
          end
        end
      end

      # A read of the new account's access cached before its membership exists would deny it here.
      context 'when no service account exists yet', :request_store do
        it 'provisions the account and starts the workload' do
          expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_call_original

          expect(execute).to be_success
        end
      end

      context 'with a batch request' do
        let(:second_occurrence) do
          create(:sbom_occurrence, project: project, package_manager: 'bundler', input_file_path: 'Gemfile',
            component_name: 'rack').tap { |occurrence| occurrence.component_version.update!(version: '2.0.9') }
        end

        let(:second_vulnerability) do
          create(:vulnerability, :with_finding, :detected, project: project, report_type: :dependency_scanning)
        end

        let(:security_update) do
          DependencyManagement::SecurityUpdate::BatchRequest.new(requests: [
            DependencyManagement::SecurityUpdate::Request.new(
              sbom_occurrence: sbom_occurrence, vulnerability: vulnerability, target_ref: project.default_branch),
            DependencyManagement::SecurityUpdate::Request.new(
              sbom_occurrence: second_occurrence, vulnerability: second_vulnerability,
              target_ref: project.default_branch)
          ])
        end

        it 'names every pair in one variable and drops the single-dependency variables' do
          response = execute
          pairs = Gitlab::Json.safe_parse(variable_value(response, 'DEPENDENCY_MANAGEMENT_REMEDIATIONS'))

          expect(pairs).to eq([
            { 'occurrence_id' => sbom_occurrence.id, 'vulnerability_id' => vulnerability.id },
            { 'occurrence_id' => second_occurrence.id, 'vulnerability_id' => second_vulnerability.id }
          ])
          expect(variable_value(response, 'DEPENDENCY_MANAGEMENT_VULNERABILITY_ID')).to be_nil
          expect(variable_value(response, 'DEPENDENCY_MANAGEMENT_SBOM_OCCURRENCE_ID')).to be_nil
          expect(variable_value(response, 'DEPENDENCY_MANAGEMENT_SOURCE_REF'))
            .to eq('dependency-management/batch/bundler/gemfile-d09ea66f')
          expect(variable_value(response, 'GIT_DEPTH')).to eq('1')
        end
      end

      context 'when dependency management service account already exists' do
        let_it_be(:existing_service_account) do
          create(:service_account,
            provisioned_by_project: project,
            organization: project.organization,
            name: DependencyManagement::ProvisionServiceAccountService::SERVICE_ACCOUNT_NAME
          )
        end

        before do
          project.add_member(existing_service_account, :guest)
        end

        it 'reuses the existing service account' do
          response = execute

          expect(response).to be_success
          expect(pipeline_from(response).user).to eq(existing_service_account)
        end
      end

      context 'when service account provisioning fails' do
        before do
          allow_next_instance_of(DependencyManagement::ProvisionServiceAccountService) do |svc|
            allow(svc).to receive(:execute)
              .and_return(ServiceResponse.error(message: 'Failed to create service account'))
          end
        end

        it 'logs the error and returns an error response' do
          expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
            an_instance_of(DependencyManagement::SecurityUpdate::UpdateServiceError),
            hash_including(class: described_class.name, project_id: project.id)
          )

          expect(execute).to be_error
          expect(execute.message).to eq('Failed to retrieve or create bot user')
        end

        it 'does not call RunWorkloadService' do
          expect(Ci::Workloads::RunWorkloadService).not_to receive(:new)
          execute
        end
      end
    end
  end
end
