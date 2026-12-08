# frozen_string_literal: true

RSpec.shared_examples 'a deployable job policy' do |factory_type|
  subject(:policy) { described_class.new(user, job) }

  let_it_be_with_refind(:project) { create(:project, :private) }
  let_it_be_with_refind(:user) { create(:user) }

  let(:job) { create(factory_type, project: project, user: user, environment: 'production', ref: 'development') }

  context 'when the job triggerer is a project maintainer' do
    before_all do
      project.add_maintainer(user)
    end

    it { expect_allowed(:update_build, :retry_job, :play_job, :unschedule_job, :keep_job_artifacts) }

    context 'when job is oudated deployment job' do
      before do
        allow(job).to receive(:has_outdated_deployment?).and_return(true)
      end

      it 'denies the job permissions' do
        expect_disallowed(:update_build, :retry_job, :play_job, :unschedule_job, :keep_job_artifacts, :cancel_build)
      end
    end

    context 'with real deployments' do
      let_it_be(:real_project) { create(:project, :repository, :private) }
      let_it_be(:commits) { real_project.repository.commits('master', limit: 2) }
      let(:environment) { create(:environment, project: real_project, name: 'production') }
      let(:pipeline_a) { create(:ci_pipeline, project: real_project, sha: commits[1].sha, ref: 'master') }
      let(:pipeline_b) { create(:ci_pipeline, project: real_project, sha: commits[0].sha, ref: 'master') }

      let(:job_a) do
        create(factory_type, :canceled, :with_deployment,
          project: real_project, user: user, pipeline: pipeline_a,
          environment: environment.name, ref: 'master')
      end

      let(:job_b) do
        create(factory_type, :success, :with_deployment,
          project: real_project, user: user, pipeline: pipeline_b,
          environment: environment.name, ref: 'master')
      end

      subject(:policy_a) { described_class.new(user, job_a) }

      before_all do
        real_project.add_maintainer(user)
      end

      before do
        job_a
        job_b.deployment.update!(status: :success, finished_at: Time.zone.now)
      end

      it 'denies retrying job A when the flag is enabled' do
        expect_disallowed(:retry_job)
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(ci_prevent_unsuccessful_outdated_deployment_retries: false)
        end

        it 'allows retrying job A' do
          expect_allowed(:retry_job)
        end
      end
    end
  end
end
