# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::DependencyFirewallEnforcementPeriod, feature_category: :dependency_firewall do
  let_it_be(:group) { create(:group) }

  describe 'validations' do
    it 'rejects a reason on an enforcing period' do
      period = build(:dependency_firewall_enforcement_period, namespace_id: group.id, reason: :toggle_off)

      expect(period).not_to be_valid
    end

    it 'requires a reason on a monitoring period' do
      period = build(:dependency_firewall_enforcement_period, :monitoring, namespace_id: group.id, reason: nil)

      expect(period).not_to be_valid
    end
  end

  describe 'reason and state check constraint' do
    it 'rejects a reason on an enforcing period in the database' do
      period = build(:dependency_firewall_enforcement_period, namespace_id: group.id, reason: :toggle_off)

      expect { period.save!(validate: false) }.to raise_error(ActiveRecord::StatementInvalid, /PG::CheckViolation/)
    end

    it 'rejects a monitoring period without a reason in the database' do
      period = build(:dependency_firewall_enforcement_period, :monitoring, namespace_id: group.id, reason: nil)

      expect { period.save!(validate: false) }.to raise_error(ActiveRecord::StatementInvalid, /PG::CheckViolation/)
    end
  end

  describe '.state_for_mode' do
    it 'maps every mode that has a period to a state' do
      states = %i[enforce monitor].map { |mode| described_class.state_for_mode(mode) }

      expect(states).to match_array(described_class.states.keys)
    end

    it 'raises for the off mode' do
      expect { described_class.state_for_mode(:off) }.to raise_error(KeyError)
    end
  end

  describe '.current_for_namespaces' do
    it 'returns only the open period of each given namespace' do
      create(:dependency_firewall_enforcement_period, namespace_id: group.id,
        started_at: 2.days.ago, ended_at: 1.day.ago)
      open_period = create(:dependency_firewall_enforcement_period, :monitoring, namespace_id: group.id,
        started_at: 1.day.ago)
      create(:dependency_firewall_enforcement_period)

      expect(described_class.current_for_namespaces([group.id])).to contain_exactly(open_period)
    end
  end

  context 'with loose foreign keys' do
    context 'when the group is deleted' do
      it_behaves_like 'cleanup by a loose foreign key', on_delete: :async_delete do
        let_it_be(:parent) { create(:group) }
        let_it_be(:model) { create(:dependency_firewall_enforcement_period, namespace_id: parent.id) }
      end
    end

    context 'when the user who changed the setting is deleted' do
      it_behaves_like 'cleanup by a loose foreign key', on_delete: :async_nullify do
        let_it_be(:parent) { create(:user) }
        let_it_be(:model) { create(:dependency_firewall_enforcement_period, changed_by_id: parent.id) }
      end
    end
  end
end
