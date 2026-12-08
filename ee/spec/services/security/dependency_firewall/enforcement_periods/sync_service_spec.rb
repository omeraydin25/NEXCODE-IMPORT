# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::DependencyFirewall::EnforcementPeriods::SyncService, feature_category: :dependency_firewall do
  let_it_be(:group) { create(:group) }

  describe '#execute' do
    context 'when the open period already matches the setting' do
      it 'writes nothing' do
        create(:dependency_firewall_enforcement_period, :monitoring, namespace_id: group.id)

        expect { described_class.new(group).execute }
          .not_to change { Security::DependencyFirewallEnforcementPeriod.pluck(:id, :ended_at) }
      end
    end

    context 'when the group also has a closed period' do
      it 'replaces the open period' do
        create(:dependency_firewall_enforcement_period, :monitoring, namespace_id: group.id, started_at: 2.days.ago,
          ended_at: 1.day.ago)
        create(:dependency_firewall_enforcement_period, namespace_id: group.id)

        described_class.new(group).execute

        expect(Security::DependencyFirewallEnforcementPeriod.find_by(namespace_id: group.id, ended_at: nil))
          .to be_monitoring
      end
    end

    it 'locks the open period inside the transaction that writes the periods' do
      recorder = ActiveRecord::QueryRecorder.new { described_class.new(group).execute }

      transaction = recorder.log
        .drop_while { |sql| !sql.start_with?('SAVEPOINT') }
        .take_while { |sql| !sql.start_with?('RELEASE SAVEPOINT') }
      expect(transaction).to include(a_string_matching(/FROM "dependency_firewall_enforcement_periods" .* FOR UPDATE/))
    end

    context 'when a concurrent sync opened a period after this sync read none' do
      let(:open_periods) { Security::DependencyFirewallEnforcementPeriod.where(namespace_id: group.id, ended_at: nil) }

      before do
        read_once = false
        allow(Security::DependencyFirewallEnforcementPeriod).to receive(:lock_current_for_namespace)
          .and_wrap_original do |original, namespace_id|
            next original.call(namespace_id) if read_once

            read_once = true
            nil
          end
      end

      context 'when that period matches the setting' do
        let!(:open_period) { create(:dependency_firewall_enforcement_period, :monitoring, namespace_id: group.id) }

        it 'succeeds and keeps a single open period', :aggregate_failures do
          expect(described_class.new(group).execute).to be_success
          expect(open_periods).to contain_exactly(open_period)
        end
      end

      context 'when that period is enforcing and the setting is off' do
        it 'raises so Sidekiq retries' do
          create(:dependency_firewall_enforcement_period, namespace_id: group.id)

          expect { described_class.new(group).execute }.to raise_error(ActiveRecord::RecordNotUnique)
        end
      end

      context 'when that period is monitoring and the setting is on' do
        it 'raises so Sidekiq retries' do
          create(:dependency_firewall_enforcement_period, :monitoring, namespace_id: group.id)
          group.namespace_settings.update!(dependency_firewall_enabled: true)

          expect { described_class.new(group).execute }.to raise_error(ActiveRecord::RecordNotUnique)
        end
      end

      context 'when that period is closed before the re-read' do
        it 'raises so Sidekiq retries' do
          create(:dependency_firewall_enforcement_period, :monitoring, namespace_id: group.id)
          allow(Security::DependencyFirewallEnforcementPeriod).to receive(:lock_current_for_namespace).and_return(nil)

          expect { described_class.new(group).execute }.to raise_error(ActiveRecord::RecordNotUnique)
        end
      end
    end

    context 'when the passed group holds a stale setting' do
      it 'records the setting saved in the database' do
        stale_group = Group.find(group.id).tap(&:namespace_settings)
        NamespaceSetting.find(group.id).update!(dependency_firewall_enabled: true)

        described_class.new(stale_group).execute

        expect(Security::DependencyFirewallEnforcementPeriod.find_by(namespace_id: group.id, ended_at: nil))
          .to be_enforcing
      end
    end
  end
end
