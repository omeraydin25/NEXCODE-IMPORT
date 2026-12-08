# frozen_string_literal: true

require 'spec_helper'
require_migration!

RSpec.describe RemoveDuoWorkflowSessionCreditsV1WorkerJobInstances, :redis, :allow_unrouted_sidekiq_calls, feature_category: :duo_agent_platform do
  let(:cron_worker) { Ai::DuoWorkflows::FetchSessionCreditsCronWorker }
  let(:namespace_worker) { Ai::DuoWorkflows::FetchNamespaceSessionCreditsWorker }
  let(:unrelated_worker) { Ai::DuoWorkflows::FailStuckWorkflowsWorker }
  # Routing rules may send every worker to the same queue, so assert on the classes
  # still queued rather than on queue sizes.
  let(:queues) { [cron_worker, namespace_worker, unrelated_worker].map(&:queue).uniq.map { |name| Sidekiq::Queue.new(name) } }

  around do |example|
    Sidekiq::Testing.disable!(&example)
  end

  before do
    queues.each(&:clear)
    allow(Sidekiq::Cron::Job).to receive(:find).and_return(nil)
  end

  after do
    queues.each(&:clear)
  end

  def queued_classes
    queues.flat_map { |queue| queue.map(&:klass) }
  end

  describe '#up' do
    it 'removes queued jobs of both v1 workers and leaves other jobs alone' do
      cron_worker.perform_async
      namespace_worker.perform_async(42, [1, 2])
      unrelated_worker.perform_async

      expect(queued_classes).to contain_exactly(cron_worker.name, namespace_worker.name, unrelated_worker.name)

      migrate!

      expect(queued_classes).to contain_exactly(unrelated_worker.name)
    end

    it 'removes the v1 cron schedule when it is still registered' do
      cron_job = instance_double(Sidekiq::Cron::Job)
      allow(Sidekiq::Cron::Job).to receive(:find)
        .with('ai_duo_workflows_fetch_session_credits_cron_worker').and_return(cron_job)

      expect(cron_job).to receive(:destroy)

      migrate!
    end
  end
end
