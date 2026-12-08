# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::BillingStateRunWorker, feature_category: :artifact_registry do
  it_behaves_like 'an idempotent worker'

  it 'is a cron worker' do
    expect(described_class < CronjobQueue).to be(true)
  end

  it 'drops a second run while the first run performs, and leaves the lift sweep alone',
    :clean_gitlab_redis_queues_metadata do
    enqueued = []

    first_run = duplicate_job(described_class, 'billing-state-run-1')
    second_run = duplicate_job(described_class, 'billing-state-run-2')
    lift_sweep = duplicate_job(ArtifactRegistry::UsageLimitLiftSweepWorker, 'usage-limit-lift-sweep-1')

    first_run.schedule { enqueued << :first_run }
    expect(enqueued).to eq([:first_run])

    first_run.perform do
      second_run.schedule { enqueued << :second_run }
      lift_sweep.schedule { enqueued << :lift_sweep }

      expect(enqueued).to eq([:first_run, :lift_sweep])
    end
  end

  describe '#perform', :saas_gitlab_com_subscriptions do
    let_it_be(:organization) { create(:organization) }

    context 'when the rollout has started' do
      before do
        stub_feature_flags(artifact_registry_billing_state_driver: organization)
      end

      it 'runs the full reconciliation' do
        expect_next_instance_of(ArtifactRegistry::BillingStateDriverService, mode: :run) do |service|
          expect(service).to receive(:execute).and_return(ServiceResponse.success(payload: { counts: {} }))
        end

        described_class.new.perform
      end

      it 'logs the counts of the run' do
        expect_next_instance_of(ArtifactRegistry::BillingStateDriverService, mode: :run) do |service|
          expect(service).to receive(:execute)
            .and_return(ServiceResponse.success(payload: { counts: { unreadable_plan: 1 } }))
        end

        worker = described_class.new
        expect(worker).to receive(:log_hash_metadata_on_done).with({ unreadable_plan: 1 })

        worker.perform
      end
    end

    context 'when the ops flag is off' do
      before do
        stub_feature_flags(artifact_registry_billing_state_crons: false,
          artifact_registry_billing_state_driver: organization)
      end

      it 'does not call the driver service' do
        expect(ArtifactRegistry::BillingStateDriverService).not_to receive(:new)

        described_class.new.perform
      end
    end

    context 'when both rollout flags are off' do
      before do
        stub_feature_flags(artifact_registry_billing_state_driver: false, artifact_registry_usage_limit_block: false)
      end

      it 'runs the reconciliation so it lifts the blocks' do
        expect_next_instance_of(ArtifactRegistry::BillingStateDriverService, mode: :run) do |service|
          expect(service).to receive(:execute).and_return(ServiceResponse.success(payload: { counts: {} }))
        end

        described_class.new.perform
      end
    end

    context 'when the usage limit flag is on for one organization' do
      before do
        stub_feature_flags(artifact_registry_usage_limit_block: organization)
      end

      it 'runs the full reconciliation' do
        expect_next_instance_of(ArtifactRegistry::BillingStateDriverService, mode: :run) do |service|
          expect(service).to receive(:execute).and_return(ServiceResponse.success(payload: { counts: {} }))
        end

        described_class.new.perform
      end
    end
  end

  describe '#perform off GitLab.com' do
    before do
      stub_feature_flags(artifact_registry_billing_state_driver: false, artifact_registry_usage_limit_block: false)
    end

    context 'with neither rollout flag on' do
      where(:instance_terms_block) { [true, false] }

      with_them do
        before do
          stub_feature_flags(artifact_registry_instance_terms_block: instance_terms_block)
        end

        it 'runs the full reconciliation' do
          expect_next_instance_of(ArtifactRegistry::BillingStateDriverService, mode: :run) do |service|
            expect(service).to receive(:execute).and_return(ServiceResponse.success(payload: { counts: {} }))
          end

          described_class.new.perform
        end
      end
    end

    context 'when the ops flag is off' do
      before do
        stub_feature_flags(artifact_registry_billing_state_crons: false)
      end

      it 'does not call the driver service' do
        expect(ArtifactRegistry::BillingStateDriverService).not_to receive(:new)

        described_class.new.perform
      end
    end
  end

  def duplicate_job(worker, jid)
    Gitlab::SidekiqMiddleware::DuplicateJobs::DuplicateJob.new(
      { 'class' => worker.name, 'args' => [], 'jid' => jid }, worker.queue
    )
  end
end
