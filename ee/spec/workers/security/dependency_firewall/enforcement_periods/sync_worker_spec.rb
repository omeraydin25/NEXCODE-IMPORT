# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::DependencyFirewall::EnforcementPeriods::SyncWorker, feature_category: :dependency_firewall do
  include ExclusiveLeaseHelpers

  let_it_be_with_reload(:group) { create(:group) }
  let_it_be(:user) { create(:user) }

  let(:periods) { Security::DependencyFirewallEnforcementPeriod.where(namespace_id: group.id) }
  let(:worker) { described_class.new }

  describe '#perform' do
    it 'opens the period that matches the saved setting, changed by the user' do
      worker.perform(group.id, user.id)

      expect(periods).to contain_exactly(have_attributes(state: 'monitoring', ended_at: nil, changed_by_id: user.id))
    end

    context 'when another sync holds the group lock' do
      it 'reschedules itself, and the rerun records the setting saved by then', :aggregate_failures do
        stub_exclusive_lease_taken("dependency_firewall_enforcement_period:#{group.id}", timeout: 10.seconds)

        expect(described_class).to receive(:perform_in).with(10.seconds, group.id, user.id)
        expect { worker.perform(group.id, user.id) }.not_to change { periods.count }

        group.namespace_settings.update!(dependency_firewall_enabled: true)
        stub_exclusive_lease("dependency_firewall_enforcement_period:#{group.id}", timeout: 10.seconds)
        worker.perform(group.id, user.id)

        expect(periods).to contain_exactly(have_attributes(state: 'enforcing', ended_at: nil))
      end
    end

    context 'when the sec database write fails' do
      it 'raises so Sidekiq retries, leaving the open period unchanged', :aggregate_failures do
        open_period = create(:dependency_firewall_enforcement_period, namespace_id: group.id)
        allow(Security::DependencyFirewallEnforcementPeriod).to receive(:create!)
          .and_raise(ActiveRecord::ConnectionNotEstablished)

        expect { worker.perform(group.id, user.id) }.to raise_error(ActiveRecord::ConnectionNotEstablished)
        expect(periods).to contain_exactly(have_attributes(id: open_period.id, ended_at: nil))
      end
    end

    context 'when the group does not exist' do
      it 'records nothing' do
        expect { worker.perform(non_existing_record_id, user.id) }
          .not_to change { Security::DependencyFirewallEnforcementPeriod.count }
      end
    end

    context 'when the user does not exist' do
      it 'records the period without a user' do
        worker.perform(group.id, non_existing_record_id)

        expect(periods).to contain_exactly(have_attributes(state: 'monitoring', changed_by_id: nil))
      end
    end
  end

  describe 'deduplication' do
    it 'uses until_executed deduplication with reschedule_once', :aggregate_failures do
      expect(described_class.get_deduplicate_strategy).to eq(:until_executed)
      expect(described_class.get_deduplication_options).to include(if_deduplicated: :reschedule_once)
    end
  end

  it 'has a concurrency limit' do
    expect(described_class.get_concurrency_limit).to eq(5)
  end

  it_behaves_like 'an idempotent worker' do
    let(:job_args) { [group.id, user.id] }

    it 'records one period for the same saved setting' do
      expect { perform_idempotent_work }.to change { periods.count }.by(1)
    end
  end
end
