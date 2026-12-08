# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::CreateDownstreamPipelineService, '#execute', feature_category: :continuous_integration do
  # Using let_it_be on user and projects for these specs can cause
  # spec-ordering failures due to the project-based permissions
  # associating them. They should be recreated every time.
  let(:user) { create(:user) }
  let(:upstream_project) { create(:project, :repository, developers: user) }
  let(:downstream_project) { create(:project, :repository) }

  let!(:upstream_pipeline) do
    create(:ci_pipeline, :created, project: upstream_project)
  end

  let(:trigger) do
    {
      trigger: {
        project: downstream_project.full_path,
        branch: 'feature'
      }
    }
  end

  let(:yaml_variables) { nil }

  let(:bridge) do
    create(
      :ci_bridge,
      status: :pending,
      user: user,
      options: trigger,
      pipeline: upstream_pipeline,
      yaml_variables: yaml_variables
    )
  end

  let(:service) { described_class.new(upstream_project, user) }
  let(:pipeline) { subject.payload }

  subject { service.execute(bridge) }

  context 'when user can create pipeline in a downstream project' do
    let(:stub_ci_yaml) { true }

    before do
      downstream_project.add_developer(user)
      stub_ci_pipeline_yaml_file(YAML.dump(rspec: { script: 'rspec' })) if stub_ci_yaml
    end

    context 'when downstream project is the same as the upstream project' do
      let(:trigger) do
        { trigger: { project: upstream_project.full_path } }
      end

      context 'detects a circular dependency' do
        it 'does not create a new pipeline' do
          expect { subject }
            .not_to change { Ci::Pipeline.count }
          expect(subject).to be_error
          expect(subject.message).to eq("Pre-conditions not met")
        end

        it 'changes status of the bridge build' do
          subject

          expect(bridge.reload).to be_failed
          expect(bridge.failure_reason).to eq 'invalid_bridge_trigger'
        end
      end

      context 'when "include" is provided' do
        let(:file_content) do
          YAML.dump(
            rspec: { script: 'rspec' },
            echo: { script: 'echo' })
        end

        let(:stub_ci_yaml) { false }

        let(:trigger) do
          {
            trigger: { include: 'child-pipeline.yml' }
          }
        end

        shared_examples 'creates a child pipeline' do
          it 'creates only one new pipeline' do
            expect { subject }
              .to change { Ci::Pipeline.count }.by(1)
            expect(subject).to be_success
          end

          it 'creates a child pipeline in the same project' do
            expect(pipeline.builds.map(&:name)).to match_array(%w[rspec echo])
            expect(pipeline.user).to eq bridge.user
            expect(pipeline.project).to eq bridge.project
            expect(bridge.reload.sourced_pipeline.pipeline).to eq pipeline
            expect(pipeline.triggered_by_pipeline).to eq upstream_pipeline
            expect(pipeline.source_bridge).to eq bridge
            expect(pipeline.source_bridge).to be_a ::Ci::Bridge
          end

          it 'updates bridge status when downstream pipeline gets processed' do
            expect(pipeline.reload).to be_created
            expect(bridge.reload).to be_success
          end

          it 'propagates parent pipeline settings to the child pipeline' do
            expect(pipeline.ref).to eq(upstream_pipeline.ref)
            expect(pipeline.sha).to eq(upstream_pipeline.sha)
            expect(pipeline.source_sha).to eq(upstream_pipeline.source_sha)
            expect(pipeline.target_sha).to eq(upstream_pipeline.target_sha)
            expect(pipeline.target_sha).to eq(upstream_pipeline.target_sha)

            expect(pipeline.trigger).to eq(bridge.trigger)
          end
        end

        before do
          upstream_project.repository.create_file(
            user, 'child-pipeline.yml', file_content, message: 'message', branch_name: 'master')

          upstream_pipeline.update!(sha: upstream_project.commit.id)
        end

        it_behaves_like 'creates a child pipeline'

        it_behaves_like 'logs downstream pipeline creation' do
          let(:downstream_pipeline) { pipeline }
          let(:expected_root_pipeline) { upstream_pipeline }
          let(:expected_hierarchy_size) { 2 }
          let(:expected_downstream_relationship) { :parent_child }
        end

        it 'updates the bridge job to success' do
          expect { subject }.to change { bridge.status }.to 'success'
          expect(subject).to be_success
        end

        context 'when Gitaly fails during the commit lookup', :aggregate_failures do
          before do
            allow(Gitlab::GitalyClient).to receive(:call).and_call_original
            allow(Gitlab::GitalyClient).to receive(:call)
              .with(anything, :commit_service, :find_commit, any_args)
              .and_raise(GRPC::Unavailable, 'connections to all backends failing')
          end

          it 'drops the bridge and raises the error' do
            expect { subject }
              .to raise_error(Gitlab::Git::CommandError, /connections to all backends failing/)
              .and not_change { Ci::Pipeline.count }

            expect(bridge.reload).to be_failed
            expect(bridge.failure_reason).to eq('data_integrity_failure')
          end

          context 'when ci_pipeline_commit_lookup_raises_gitaly_errors is disabled' do
            before do
              stub_feature_flags(ci_pipeline_commit_lookup_raises_gitaly_errors: false)
            end

            it 'reports a missing commit' do
              expect(subject).to be_error
              expect(bridge.reload.failure_reason).to eq('downstream_pipeline_creation_failed')
              expect(bridge.downstream_errors).to include('Commit not found')
            end
          end
        end

        context 'when every job in the child pipeline has a rules error' do
          let(:file_content) do
            YAML.dump(
              rspec: {
                script: 'rspec',
                rules: [{ changes: { paths: ['README.md'], compare_to: 'invalid-ref' } }]
              })
          end

          it 'does not create the child pipeline and drops the bridge', :aggregate_failures do
            expect { subject }.not_to change { Ci::Pipeline.count }
            expect(subject).to be_error

            expect(bridge.reload).to be_failed
            expect(bridge.failure_reason).to eq('downstream_pipeline_creation_failed')
            expect(bridge.downstream_errors).to contain_exactly(
              a_string_including('The resulting pipeline would have been empty')
            )
          end
        end

        shared_examples 'bridge with a strategy' do
          it 'updates the bridge status to `running`' do
            expect { subject }.to change { bridge.status }.from('pending').to('running')
          end

          # Inline so that PipelineBridgeStatusWorker, if wrongly enqueued for the failed
          # child pipeline, would fail the bridge before the service drops it.
          context 'when the child pipeline has a config error', :sidekiq_inline do
            let(:file_content) { YAML.dump(invalid: { yaml: 'error' }) }

            it 'drops the bridge and stores the error messages', :aggregate_failures do
              expect { subject }.to change { Ci::Pipeline.count }.by(1)
              expect(subject).to be_error
              expect(subject.message)
                .to match_array(["jobs invalid config should implement the script:, run:, or trigger: keyword"])

              expect(pipeline.reload).to be_failed
              expect(bridge.reload).to be_failed
              expect(bridge.failure_reason).to eq('downstream_pipeline_creation_failed')
              expect(bridge.downstream_errors)
                .to match_array(["jobs invalid config should implement the script:, run:, or trigger: keyword"])
            end
          end
        end

        context 'when bridge has strategy: depend' do
          let(:trigger) do
            {
              trigger: { include: 'child-pipeline.yml', strategy: 'depend' }
            }
          end

          it_behaves_like 'bridge with a strategy'
        end

        context 'when bridge has strategy: mirror' do
          let(:trigger) do
            {
              trigger: { include: 'child-pipeline.yml', strategy: 'mirror' }
            }
          end

          it_behaves_like 'bridge with a strategy'
        end

        context 'when latest sha for the ref changed in the meantime' do
          before do
            upstream_project.repository.create_file(
              user, 'another-change', 'test', message: 'message', branch_name: 'master')
          end

          # it does not auto-cancel pipelines from the same family
          it_behaves_like 'creates a child pipeline'
        end

        context 'when the parent pipeline ref has been deleted' do
          shared_examples 'does not create a child pipeline for the deleted ref' do
            it 'does not create a child pipeline' do
              expect(pipeline).not_to be_persisted
              expect(pipeline.errors.full_messages).to include('Reference not found')
            end
          end

          context 'when the ref was a merge train ref' do
            let(:merge_request) { create(:merge_request, source_project: upstream_project) }

            let(:file_content) do
              YAML.dump(
                rspec: { script: 'rspec', rules: [{ when: 'always' }] },
                echo: { script: 'echo', rules: [{ when: 'always' }] })
            end

            before do
              upstream_project.repository.create_ref(upstream_pipeline.sha, merge_request.train_ref_path)
              upstream_pipeline.update!(
                ref: merge_request.train_ref_path, source: :merge_request_event, merge_request: merge_request)
              upstream_project.repository.delete_refs(merge_request.train_ref_path)
            end

            it_behaves_like 'creates a child pipeline'

            it 'fetches only the persistent pipeline ref in child jobs' do
              build = pipeline.builds.first

              expect(Ci::BuildRunnerPresenter.new(build).refspecs).to eq([
                "+#{pipeline.sha}:#{pipeline.persistent_ref.path}"
              ])
            end
          end

          context 'when the ref was a branch' do
            before do
              upstream_project.repository.add_branch(user, 'deleted-branch', upstream_pipeline.sha)
              upstream_pipeline.update!(ref: 'deleted-branch')
              upstream_project.repository.rm_branch(user, 'deleted-branch')
            end

            it_behaves_like 'does not create a child pipeline for the deleted ref'
          end

          context 'when the ref was a tag' do
            before do
              upstream_project.repository.add_tag(user, 'deleted-tag', upstream_pipeline.sha)
              upstream_pipeline.update!(ref: 'deleted-tag', tag: true)
              upstream_project.repository.rm_tag(user, 'deleted-tag')
            end

            it_behaves_like 'does not create a child pipeline for the deleted ref'
          end
        end

        context 'when a child job uses needs:pipeline:job with optional: true' do
          let(:yaml_variables) do
            [{ key: 'PARENT_PIPELINE_ID', value: upstream_pipeline.id.to_s, public: true }]
          end

          let(:file_content) do
            YAML.dump(
              'use-artifact': {
                script: 'cat artifact.txt',
                needs: [
                  { pipeline: '$PARENT_PIPELINE_ID', job: 'create-artifact', optional: true }
                ]
              }
            )
          end

          it 'creates the child pipeline and persists the optional cross-pipeline need' do
            expect { subject }.to change { Ci::Pipeline.count }.by(1)
            expect(subject).to be_success

            build = pipeline.builds.find_by(name: 'use-artifact')
            expect(build.options[:cross_dependencies]).to eq(
              [{ pipeline: '$PARENT_PIPELINE_ID', job: 'create-artifact', artifacts: true, optional: true }]
            )
          end

          context 'when the needed job exists in the parent pipeline' do
            let!(:upstream_job) do
              create(:ci_build, :success, pipeline: upstream_pipeline, name: 'create-artifact')
            end

            it 'resolves the cross-pipeline dependency and is valid' do
              subject

              build = pipeline.builds.find_by(name: 'use-artifact')
              expect(Ci::BuildDependencies.new(build).all).to contain_exactly(upstream_job)
              expect(build).to have_valid_build_dependencies
            end
          end

          context 'when the needed job does not exist in the parent pipeline' do
            it 'has no cross-pipeline dependency but is still valid because it is optional' do
              subject

              build = pipeline.builds.find_by(name: 'use-artifact')
              expect(Ci::BuildDependencies.new(build).all).to be_empty
              expect(build).to have_valid_build_dependencies
            end
          end

          context 'when the need is not optional and the job does not exist in the parent pipeline' do
            let(:file_content) do
              YAML.dump(
                'use-artifact': {
                  script: 'cat artifact.txt',
                  needs: [
                    { pipeline: '$PARENT_PIPELINE_ID', job: 'create-artifact' }
                  ]
                }
              )
            end

            it 'creates the build but its dependencies are invalid' do
              subject

              build = pipeline.builds.find_by(name: 'use-artifact')
              expect(build).not_to have_valid_build_dependencies
            end
          end
        end

        # Variables in a `trigger:include` path are expanded by the downstream pipeline, not by the
        # trigger job. The specs below document what follows from that, because the resolution
        # context is not the one the include path is written in. See
        # https://gitlab.com/gitlab-org/gitlab/-/issues/613105
        context 'when the include path references a variable' do
          context 'when the variable is a YAML variable of the trigger job' do
            let(:yaml_variables) do
              [{ key: 'PIPELINE_MODE', value: 'child', public: true }]
            end

            let(:trigger) do
              { trigger: { include: '$PIPELINE_MODE-pipeline.yml' } }
            end

            it_behaves_like 'creates a child pipeline'

            # The trigger job's YAML variables only reach the expansion because they are forwarded
            # to the downstream pipeline. Opting out of forwarding them therefore also removes them
            # from the expansion, and the path resolves to an empty string.
            context 'when yaml variables are not forwarded' do
              let(:trigger) do
                {
                  trigger: {
                    include: '$PIPELINE_MODE-pipeline.yml',
                    forward: { yaml_variables: false }
                  }
                }
              end

              it 'does not resolve the include path' do
                expect(subject).to be_error
                expect(subject.message)
                  .to include('Local file `-pipeline.yml` does not exist!')
              end
            end
          end

          context 'when the variable is a project CI/CD variable' do
            let(:trigger) do
              { trigger: { include: '$PIPELINE_MODE-pipeline.yml' } }
            end

            before do
              create(:ci_variable, project: upstream_project, key: 'PIPELINE_MODE', value: 'child')
            end

            it_behaves_like 'creates a child pipeline'

            context 'when yaml variables are not forwarded' do
              let(:trigger) do
                {
                  trigger: {
                    include: '$PIPELINE_MODE-pipeline.yml',
                    forward: { yaml_variables: false }
                  }
                }
              end

              it_behaves_like 'creates a child pipeline'
            end
          end

          context 'when the variable is predefined' do
            let(:trigger) do
              { trigger: { include: 'ci/$CI_PIPELINE_SOURCE.yml' } }
            end

            before do
              upstream_project.repository.create_file(
                user, 'ci/push.yml', YAML.dump(from_push: { script: 'echo "from push"' }),
                message: 'message', branch_name: 'master')
              upstream_project.repository.create_file(
                user, 'ci/parent_pipeline.yml', YAML.dump(from_parent: { script: 'echo "from parent"' }),
                message: 'message', branch_name: 'master')

              upstream_pipeline.update!(sha: upstream_project.commit.id)
            end

            it 'resolves to the source of the downstream pipeline, not the upstream one' do
              expect(subject).to be_success
              expect(pipeline.builds.map(&:name)).to contain_exactly('from_parent')
            end
          end

          context 'when a forwarded YAML variable shadows a project variable of the same name' do
            let(:yaml_variables) do
              [{ key: 'COMPONENT', value: 'from-yaml', public: true }]
            end

            let(:trigger) do
              { trigger: { include: 'ci/$COMPONENT.yml' } }
            end

            before do
              create(:ci_variable, project: upstream_project, key: 'COMPONENT', value: 'from-project')

              upstream_project.repository.create_file(
                user, 'ci/from-yaml.yml', YAML.dump(yaml_variable_won: { script: 'echo yaml' }),
                message: 'message', branch_name: 'master')
              upstream_project.repository.create_file(
                user, 'ci/from-project.yml', YAML.dump(project_variable_won: { script: 'echo project' }),
                message: 'message', branch_name: 'master')

              upstream_pipeline.update!(sha: upstream_project.commit.id)
            end

            it 'resolves the forwarded pipeline variable, which overrides project variables' do
              expect(subject).to be_success
              expect(pipeline.builds.map(&:name)).to contain_exactly('yaml_variable_won')
            end
          end

          context 'when the variable is scoped to the environment of the trigger job' do
            let(:trigger) do
              { trigger: { include: 'ci/$DEPLOY_CONFIG.yml' } }
            end

            let(:bridge) do
              create(:ci_bridge, status: :pending, user: user, options: trigger,
                pipeline: upstream_pipeline, environment: 'production')
            end

            before do
              create(:ci_variable, project: upstream_project, key: 'DEPLOY_CONFIG',
                value: 'default-config', environment_scope: '*')
              create(:ci_variable, project: upstream_project, key: 'DEPLOY_CONFIG',
                value: 'production-config', environment_scope: 'production')

              upstream_project.repository.create_file(
                user, 'ci/default-config.yml', YAML.dump(default_config: { script: 'echo default' }),
                message: 'message', branch_name: 'master')
              upstream_project.repository.create_file(
                user, 'ci/production-config.yml', YAML.dump(production_config: { script: 'echo prod' }),
                message: 'message', branch_name: 'master')

              upstream_pipeline.update!(sha: upstream_project.commit.id)
            end

            it 'resolves the unscoped variable, ignoring the environment of the trigger job', :aggregate_failures do
              expect(subject).to be_success
              expect(pipeline.builds.map(&:name)).to contain_exactly('default_config')
              expect(bridge.scoped_variables.to_hash['DEPLOY_CONFIG']).to eq('production-config')
            end
          end
        end

        context 'when the parent is a merge request pipeline' do
          let(:merge_request) { create(:merge_request, source_project: bridge.project, target_project: bridge.project) }
          let(:file_content) do
            YAML.dump(
              workflow: { rules: [{ if: '$CI_MERGE_REQUEST_ID' }] },
              rspec: { script: 'rspec' },
              echo: { script: 'echo' })
          end

          before do
            bridge.pipeline.update!(source: :merge_request_event, merge_request: merge_request)
          end

          it_behaves_like 'creates a child pipeline'

          it 'propagates the merge request to the child pipeline' do
            expect(pipeline.merge_request).to eq(merge_request)
            expect(pipeline).to be_merge_request
          end
        end

        context 'when upstream pipeline has a parent pipeline' do
          before do
            create(:ci_sources_pipeline,
              source_pipeline: create(:ci_pipeline, project: upstream_pipeline.project),
              pipeline: upstream_pipeline
            )
          end

          it 'creates the pipeline' do
            expect { subject }
              .to change { Ci::Pipeline.count }.by(1)
            expect(subject).to be_success

            expect(bridge.reload).to be_success
          end

          it_behaves_like 'logs downstream pipeline creation' do
            let(:downstream_pipeline) { pipeline }
            let(:expected_root_pipeline) { upstream_pipeline.parent_pipeline }
            let(:expected_hierarchy_size) { 3 }
            let(:expected_downstream_relationship) { :parent_child }
          end
        end

        context 'when upstream pipeline has a parent pipeline, which has a parent pipeline' do
          before do
            parent_of_upstream_pipeline = create(:ci_pipeline, project: upstream_pipeline.project)

            create(:ci_sources_pipeline,
              source_pipeline: create(:ci_pipeline, project: upstream_pipeline.project),
              pipeline: parent_of_upstream_pipeline
            )

            create(:ci_sources_pipeline,
              source_pipeline: parent_of_upstream_pipeline,
              pipeline: upstream_pipeline
            )
          end

          it 'does not create a second descendant pipeline' do
            expect { subject }
              .not_to change { Ci::Pipeline.count }

            expect(bridge.reload).to be_failed
            expect(bridge.failure_reason).to eq 'reached_max_descendant_pipelines_depth'
          end
        end

        context 'when upstream pipeline has two level upstream pipelines from different projects' do
          before do
            upstream_of_upstream_of_upstream_pipeline = create(:ci_pipeline)
            upstream_of_upstream_pipeline = create(:ci_pipeline)

            create(:ci_sources_pipeline,
              source_pipeline: upstream_of_upstream_of_upstream_pipeline,
              pipeline: upstream_of_upstream_pipeline
            )

            create(:ci_sources_pipeline,
              source_pipeline: upstream_of_upstream_pipeline,
              pipeline: upstream_pipeline
            )
          end

          it 'create the pipeline' do
            expect { subject }.to change { Ci::Pipeline.count }.by(1)
            expect(subject).to be_success
          end
        end

        context 'when downstream project does not allow user-defined variables for child pipelines' do
          let(:yaml_variables) { [{ key: 'BRIDGE', value: '$PIPELINE_VARIABLE-var', public: true }] }

          before do
            upstream_pipeline.project.update!(ci_pipeline_variables_minimum_override_role: :maintainer)
          end

          it 'creates a new pipeline allowing variables to be passed downstream' do
            expect { subject }.to change { Ci::Pipeline.count }.by(1)
            expect(subject).to be_success
          end

          it 'passes variables downstream from the bridge' do
            pipeline.variables.map(&:key).tap do |variables|
              expect(variables).to include 'BRIDGE'
            end
          end
        end

        context 'when multi-project pipeline runs from child pipelines bridge job' do
          before do
            stub_ci_pipeline_yaml_file(YAML.dump(rspec: { script: 'rspec' }))
          end

          # instantiate new service, to clear memoized values from child pipeline run
          subject(:execute_with_trigger_project_bridge) do
            described_class.new(upstream_project, user).execute(trigger_project_bridge)
          end

          let!(:child_pipeline) do
            service.execute(bridge)
            bridge.downstream_pipeline
          end

          let!(:trigger_downstream_project) do
            {
              trigger: {
                project: downstream_project.full_path,
                branch: 'feature'
              }
            }
          end

          let!(:trigger_project_bridge) do
            create(
              :ci_bridge, status: :pending, user: user, options: trigger_downstream_project, pipeline: child_pipeline
            )
          end

          it 'creates a new pipeline' do
            expect { execute_with_trigger_project_bridge }
              .to change { Ci::Pipeline.count }.by(1)

            new_pipeline = trigger_project_bridge.downstream_pipeline

            expect(new_pipeline.child?).to be(false)
            expect(new_pipeline.triggered_by_pipeline).to eq child_pipeline
            expect(trigger_project_bridge.reload).not_to be_failed
          end
        end
      end
    end

    context 'when trigger:include:artifact is used' do
      let(:stub_ci_yaml) { false }

      let!(:build_job) { create(:ci_build, pipeline: upstream_pipeline, name: 'build') }

      let!(:deploy_artifact) do
        create(:ci_job_artifact, :public, :archive, job: build_job, expire_at: build_job.artifacts_expire_at)
      end

      let(:trigger) do
        { trigger: { include: [{ job: 'build', artifact: 'deploy.yml' }] } }
      end

      before do
        # We need to create a metadata artifact, otherwise we can't extract the deploy.yml artifact.
        create(:ci_job_artifact, :metadata, :public, job: build_job, expire_at: build_job.artifacts_expire_at)
        build_job.reload

        allow_next_instance_of(Gitlab::Ci::ArtifactFileReader) do |reader|
          allow(reader).to receive(:read).with('deploy.yml', max_size: anything).and_return(artifact_content)
        end
      end

      context 'when the artifact is a job definition' do
        let(:artifact_content) do
          <<~YAML
            deploy:
              script: run deploy
          YAML
        end

        it 'creates the downstream pipeline successfully' do
          expect { subject }.to change { Ci::Pipeline.count }.by(1)
          expect(subject).to be_success

          pipeline = subject.payload

          expect(pipeline.builds.map(&:name)).to contain_exactly('deploy')
        end
      end

      context 'when the artifact is an include definition' do
        let(:artifact_content) do
          <<~YAML
            include: 'test.yml'
          YAML
        end

        let(:test_content) do
          <<~YAML
            test:
              script: run tests
          YAML
        end

        before do
          upstream_project.repository.create_file(
            user, 'test.yml', test_content, message: 'message', branch_name: upstream_project.default_branch
          )
          upstream_pipeline.update!(sha: upstream_project.commit.id)
        end

        it 'creates the downstream pipeline successfully' do
          expect { subject }.to change { Ci::Pipeline.count }.by(1)
          expect(subject).to be_success

          pipeline = subject.payload

          expect(pipeline.builds.map(&:name)).to contain_exactly('test')
        end

        context 'when the include definition contains a variable' do
          let(:artifact_content) do
            <<~YAML
              include: "$FILE_PATH.yml"
            YAML
          end

          before do
            upstream_project.variables.create!(key: 'FILE_PATH', value: 'test')
          end

          it 'creates the downstream pipeline successfully' do
            expect { subject }.to change { Ci::Pipeline.count }.by(1)
            expect(subject).to be_success

            pipeline = subject.payload

            expect(pipeline.builds.map(&:name)).to contain_exactly('test')
          end
        end
      end
    end
  end
end
