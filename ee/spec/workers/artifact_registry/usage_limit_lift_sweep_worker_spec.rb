# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::UsageLimitLiftSweepWorker, feature_category: :artifact_registry do
  it_behaves_like 'an idempotent worker'

  it 'is a cron worker' do
    expect(described_class < CronjobQueue).to be(true)
  end

  it 'drops a second sweep while the first sweep performs, and leaves the full run alone',
    :clean_gitlab_redis_queues_metadata do
    enqueued = []

    first_sweep = duplicate_job(described_class, 'usage-limit-lift-sweep-1')
    second_sweep = duplicate_job(described_class, 'usage-limit-lift-sweep-2')
    full_run = duplicate_job(ArtifactRegistry::BillingStateRunWorker, 'billing-state-run-1')

    first_sweep.schedule { enqueued << :first_sweep }
    expect(enqueued).to eq([:first_sweep])

    first_sweep.perform do
      second_sweep.schedule { enqueued << :second_sweep }
      full_run.schedule { enqueued << :full_run }

      expect(enqueued).to eq([:first_sweep, :full_run])
    end
  end

  describe '#perform', :saas_gitlab_com_subscriptions do
    let_it_be(:organization) { create(:organization) }

    context 'when the rollout has started' do
      before do
        stub_feature_flags(artifact_registry_usage_limit_block: organization)
      end

      it 'runs the lift sweep' do
        expect_next_instance_of(ArtifactRegistry::BillingStateDriverService, mode: :sweep) do |service|
          expect(service).to receive(:execute).and_return(ServiceResponse.success(payload: { counts: {} }))
        end

        described_class.new.perform
      end

      it 'logs the counts of the sweep' do
        expect_next_instance_of(ArtifactRegistry::BillingStateDriverService, mode: :sweep) do |service|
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
          artifact_registry_usage_limit_block: organization)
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

      it 'does not call the driver service' do
        expect(ArtifactRegistry::BillingStateDriverService).not_to receive(:new)

        described_class.new.perform
      end
    end

    context 'when only the driver flag is on' do
      before do
        stub_feature_flags(artifact_registry_billing_state_driver: organization,
          artifact_registry_usage_limit_block: false)
      end

      it 'does not call the driver service' do
        expect(ArtifactRegistry::BillingStateDriverService).not_to receive(:new)

        described_class.new.perform
      end
    end

    context 'when the instance terms flag is off' do
      before do
        stub_feature_flags(artifact_registry_usage_limit_block: organization,
          artifact_registry_instance_terms_block: false)
      end

      it 'still runs the lift sweep' do
        expect_next_instance_of(ArtifactRegistry::BillingStateDriverService, mode: :sweep) do |service|
          expect(service).to receive(:execute).and_return(ServiceResponse.success(payload: { counts: {} }))
        end

        described_class.new.perform
      end
    end
  end

  describe '#perform off GitLab.com', :without_license do
    before do
      stub_feature_flags(artifact_registry_billing_state_driver: false, artifact_registry_usage_limit_block: false)
      License.reset_current
    end

    after do
      License.reset_current
    end

    context 'with an online cloud license' do
      before do
        create_current_license(cloud_licensing_enabled: true, offline_cloud_licensing_enabled: false)
      end

      it 'runs the lift sweep with neither rollout flag on' do
        expect_next_instance_of(ArtifactRegistry::BillingStateDriverService, mode: :sweep) do |service|
          expect(service).to receive(:execute).and_return(ServiceResponse.success(payload: { counts: {} }))
        end

        described_class.new.perform
      end

      context 'when the instance terms flag is off' do
        before do
          stub_feature_flags(artifact_registry_instance_terms_block: false)
        end

        it 'does not call the driver service' do
          expect(ArtifactRegistry::BillingStateDriverService).not_to receive(:new)

          described_class.new.perform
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

    context 'with a license that is not connected' do
      where(:case_name, :license_options) do
        [
          ['an offline cloud license', { cloud_licensing_enabled: true, offline_cloud_licensing_enabled: true }],
          ['a legacy license', { cloud_licensing_enabled: false }]
        ]
      end

      with_them do
        before do
          create_current_license(license_options)
        end

        it 'does not call the driver service' do
          expect(ArtifactRegistry::BillingStateDriverService).not_to receive(:new)

          described_class.new.perform
        end
      end
    end

    context 'with no license' do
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
