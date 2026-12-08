# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::RetryJobService, feature_category: :continuous_integration do
  let_it_be(:user) { create(:user) }

  let(:pipeline) { create(:ci_pipeline, project: project) }
  let(:build) { create(:ee_ci_build, :success, pipeline: pipeline, secrets: secrets) }
  let(:secrets) { nil }

  subject(:service) { described_class.new(project, user) }

  before do
    stub_not_protect_default_branch

    project.add_developer(user)
  end

  it_behaves_like 'restricts access to protected environments' do
    subject { service.execute(build)[:job] }
  end

  describe '#clone!' do
    context 'when user has ability to execute build' do
      let_it_be(:namespace) { create(:namespace) }
      let_it_be(:project) { create(:project, namespace: namespace, creator: user) }

      let(:new_build) { service.clone!(build) }

      context 'dast' do
        let_it_be(:dast_site_profile) { create(:dast_site_profile, project: project) }
        let_it_be(:dast_scanner_profile) { create(:dast_scanner_profile, project: project) }

        before do
          # Reload required to avoid CrossDatabaseModificationAcrossUnsupportedTablesError on 'gitlab_sec, gitlab_ci'
          build.reload
          build.update!(dast_site_profile: dast_site_profile, dast_scanner_profile: dast_scanner_profile)
        end

        it 'clones the profile associations', :aggregate_failures do
          expect_next_instance_of(Ci::CopyCrossDatabaseAssociationsService) do |service|
            expect(service).to receive(:execute).with(build, Ci::Build).and_call_original
          end

          new_build.reload

          expect(new_build.dast_site_profile).to eq(dast_site_profile)
          expect(new_build.dast_scanner_profile).to eq(dast_scanner_profile)
          expect(new_build).not_to be_failed
        end
      end

      context 'when build has secrets' do
        let(:secrets) do
          {
            'DATABASE_PASSWORD' => {
              'vault' => {
                'engine' => { 'name' => 'kv-v2', 'path' => 'kv-v2' },
                'path' => 'production/db',
                'field' => 'password'
              }
            }
          }
        end

        it 'clones secrets' do
          expect(new_build.secrets).to eq(secrets)
        end
      end

      it_behaves_like 'authorizing CI jobs' do
        subject { new_build }
      end
    end
  end

  describe '#execute', :freeze_time do
    let(:new_build) { service.execute(build)[:job] }

    context 'when the CI quota is exceeded' do
      let_it_be(:namespace) { create(:namespace, :with_used_build_minutes_limit) }
      let_it_be(:project) { create(:project, namespace: namespace, creator: user) }

      context 'when there are no runners available' do
        it { expect(new_build).not_to be_failed }
      end

      context 'when shared runners are available' do
        let_it_be(:runner) { create(:ci_runner, :instance, :online) }

        it 'fails the build' do
          expect(new_build).to be_failed
          expect(new_build.failure_reason).to eq('ci_quota_exceeded')
        end

        context 'with private runners' do
          let_it_be(:private_runner) { create(:ci_runner, :project, :online, projects: [project]) }

          it { expect(new_build).not_to be_failed }
        end
      end
    end

    context 'when allowed_plans are not matched', :saas do
      let_it_be(:premium_plan) { create(:premium_plan) }
      let_it_be(:ultimate_plan) { create(:ultimate_plan) }
      let_it_be(:namespace) { create(:namespace_with_plan, plan: :premium_plan) }
      let_it_be(:project) { create(:project, namespace: namespace) }

      context 'when there are no runners available' do
        it { expect(new_build).not_to be_failed }
      end

      context 'when shared runners are available' do
        let_it_be(:runner) do
          create(:ci_runner, :instance, :online, allowed_plan_name_uids: [Plan::PLAN_NAME_UID_LIST[:ultimate]])
        end

        it 'fails the build' do
          expect(new_build).to be_failed
          expect(new_build.failure_reason).to eq('no_matching_runner')
        end

        context 'with private runners' do
          let_it_be(:private_runner) { create(:ci_runner, :project, :online, projects: [project]) }

          it { expect(new_build).not_to be_failed }
        end
      end
    end

    context 'when both CI quota and allowed_plans are violated', :saas do
      let_it_be(:ultimate_plan) { create(:ultimate_plan) }
      let_it_be(:namespace) { create(:namespace_with_plan, :with_used_build_minutes_limit, plan: :premium_plan) }
      let_it_be(:project) { create(:project, namespace: namespace, creator: user) }

      context 'when there are no runners available' do
        it { expect(new_build).not_to be_failed }
      end

      context 'when shared runners are available' do
        let_it_be(:runner) do
          create(:ci_runner, :instance, :online, allowed_plan_name_uids: [Plan::PLAN_NAME_UID_LIST[:ultimate]])
        end

        it 'fails the build' do
          expect(new_build).to be_failed
          expect(new_build.failure_reason).to eq('ci_quota_exceeded')
        end
      end
    end
  end

  describe '#execute for an automatic retry by the security policy bot' do
    let_it_be_with_reload(:project) { create(:project) }
    let_it_be(:bot) { create(:user, :security_policy_bot) }

    let(:current_user) { bot }
    let(:job_user) { bot }
    let(:auto_retry) { true }
    let(:variables) { [] }
    let(:source) { :pipeline_execution_policy_schedule }
    let(:pipeline) { create(:ci_pipeline, project: project, source: source, user: job_user) }
    let(:build) { create(:ee_ci_build, :failed, pipeline: pipeline, user: job_user) }

    subject(:execute) do
      described_class.new(project, current_user, rate_limit: false, auto_retry: auto_retry)
        .execute(build, variables: variables)
    end

    before_all do
      project.add_guest(bot)
    end

    shared_examples 'denies the retry' do
      it 'raises an access denied error' do
        expect { execute }.to raise_error(Gitlab::Access::AccessDeniedError)
      end
    end

    where(source: %i[pipeline_execution_policy_schedule security_orchestration_policy])

    with_them do
      it 'retries the job as the bot', :aggregate_failures do
        response = execute

        expect(response).to be_success
        expect(response[:job]).to be_persisted
        expect(response[:job].user).to eq(bot)
        expect(build.reload).to be_retried
      end
    end

    context 'when the ref is protected' do
      before do
        create(:protected_branch, project: project, name: pipeline.ref)
      end

      it 'retries the job' do
        expect(execute).to be_success
      end
    end

    context 'when the job deploys to a protected environment the bot cannot deploy to' do
      let(:environment) { create(:environment, project: project, name: 'production') }
      let(:build) do
        create(:ee_ci_build, :failed, pipeline: pipeline, user: job_user, environment: environment.name)
      end

      before do
        stub_licensed_features(protected_environments: true)
        create(:protected_environment, name: environment.name, project: project)
      end

      it 'drops the retried job', :aggregate_failures do
        new_job = execute[:job]

        expect(new_job).to be_failed
        expect(new_job.failure_reason).to eq('protected_environment_failure')
      end
    end

    context 'when the project is archived' do
      before do
        project.update!(archived: true)
      end

      it_behaves_like 'denies the retry'
    end

    context 'when the retry is not automatic' do
      let(:auto_retry) { false }

      it_behaves_like 'denies the retry'
    end

    context 'when variables are passed' do
      let(:variables) { [{ key: 'FOO', secret_value: 'bar' }] }

      it_behaves_like 'denies the retry'
    end

    context 'when the pipeline was not created by a security policy' do
      where(source: %i[push schedule web api ondemand_dast_scan container_registry_push parent_pipeline])

      with_them do
        it_behaves_like 'denies the retry'
      end
    end

    context 'when the job belongs to another user' do
      let(:job_user) { user }

      it_behaves_like 'denies the retry'
    end

    context 'when the job has no user' do
      let(:current_user) { nil }
      let(:job_user) { nil }

      it_behaves_like 'denies the retry'
    end

    context 'when the current user is not a bot' do
      let(:current_user) { user }
      let(:job_user) { user }

      it 'retries the job through the regular permission check' do
        expect(execute).to be_success
      end
    end

    context 'when the bot is not the security policy bot of the project' do
      let_it_be(:other_bot) { create(:user, :security_policy_bot) }

      let(:current_user) { other_bot }
      let(:job_user) { other_bot }

      # Stubbed instead of adding other_bot as a member: project.security_policy_bot
      # takes any member policy bot, so a second one would make the guard nondeterministic.
      before do
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(other_bot, :create_pipeline, project).and_return(true)
      end

      it_behaves_like 'denies the retry'
    end

    context 'when identity verification denies the bot' do
      before do
        allow_next_instance_of(::Users::IdentityVerification::AuthorizeCi) do |authorize|
          allow(authorize).to receive(:authorize_run_jobs!)
            .and_raise(::Users::IdentityVerification::Error, 'Identity verification is required')
        end
      end

      it_behaves_like 'denies the retry'
    end

    context 'when the auto_retry_security_policy_bot_jobs feature flag is disabled' do
      before do
        stub_feature_flags(auto_retry_security_policy_bot_jobs: false)
      end

      it_behaves_like 'denies the retry'
    end
  end
end
