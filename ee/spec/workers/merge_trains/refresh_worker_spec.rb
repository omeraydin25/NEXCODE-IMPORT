# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeTrains::RefreshWorker, feature_category: :merge_trains do
  let(:worker) { described_class.new }

  it 'has the `until_executed` deduplicate strategy' do
    expect(described_class.get_deduplicate_strategy).to eq(:until_executed)
  end

  it 'has an option to reschedule once if deduplicated' do
    expect(described_class.get_deduplication_options).to include({ if_deduplicated: :reschedule_once })
  end

  it_behaves_like 'a worker with a concurrency limit scope',
    type: :root_namespace, max_percentage: 0.4, feature_flag: :ci_pipeline_execution_concurrency_limit_scope_wave_one

  # If the job inherits the link of a session, the train pipelines and merges of the human of that session run as
  # the service account. See https://gitlab.com/gitlab-org/gitlab/-/work_items/637329.
  describe 'composite identity of the enqueuing context', :request_store, :clean_gitlab_redis_queues_metadata do
    let_it_be(:service_account) { create(:user, :ai_service_account) }
    let_it_be(:user) { create(:user) }

    it 'opts out of the composite identity passthrough' do
      expect(described_class.skip_composite_identity_passthrough?).to be(true)
    end

    it 'does not give the link of a session to the job', :aggregate_failures do
      # The link that the OAuth token of a session makes.
      ::Gitlab::Auth::Identity.link_from_scoped_user(service_account, user, context: :authentication)

      expect { described_class.perform_async(non_existing_record_id, 'master') }
        .to change { described_class.jobs.size }.by(1)
      expect(described_class.jobs.last).not_to have_key(::Gitlab::Auth::Identity::COMPOSITE_IDENTITY_SIDEKIQ_ARG)
    end
  end

  describe '#perform' do
    subject { worker.perform(target_project_id, target_branch) }

    let(:project) { create(:project) }
    let(:target_project_id) { project.id }
    let(:target_branch) { 'master' }

    include_examples 'an idempotent worker' do
      let(:job_args) { [target_project_id, target_branch] }
    end

    it 'logs the refresh outcome' do
      allow_next_instance_of(MergeTrains::RefreshService) do |service|
        allow(service).to receive(:execute)
          .and_return(ServiceResponse.success(payload: { cars_processed: 3, deferred: true }))
      end

      expect(worker).to receive(:log_hash_metadata_on_done).with({ cars_processed: 3, deferred: true })

      worker.perform(target_project_id, target_branch)
    end
  end
end
