# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::ActionCatalog, feature_category: :security_policy_management do
  describe '.known?' do
    it 'knows the two dispatched action types', :aggregate_failures do
      expect(described_class).to be_known('set_setting')
      expect(described_class).to be_known('log_audit_trail')
    end

    it 'knows block, which the gate consumes: a block decision is not an unhandled action' do
      expect(described_class).to be_known('block')
    end

    it 'knows ask_user, which the tool call gate consumes' do
      expect(described_class).to be_known('ask_user')
    end

    it 'does not know an action type outside the catalogue' do
      expect(described_class).not_to be_known('require_approval')
    end
  end

  describe '.writes?' do
    it 'marks only the setting writer, which the conflict rule bounds', :aggregate_failures do
      expect(described_class).to be_writes('set_setting')
      expect(described_class).not_to be_writes('log_audit_trail')
      expect(described_class).not_to be_writes('block')
    end
  end

  describe '.executor_for' do
    it 'runs the setting writer in enforce mode only', :aggregate_failures do
      expect(described_class.executor_for('set_setting', enforce: true))
        .to eq('Govern::PolicyEngine::ConvergeProjectSettingExecutor')
      expect(described_class.executor_for('set_setting', enforce: false)).to be_nil
    end

    it 'runs the audit trail in every mode, because an audit-mode policy exists for it' do
      [true, false].each do |enforce|
        expect(described_class.executor_for('log_audit_trail', enforce: enforce))
          .to eq('Govern::PolicyEngine::LogAuditTrailExecutor')
      end
    end

    it 'dispatches block nowhere: the gate consumes its decisions at the save point' do
      expect(described_class.executor_for('block', enforce: true)).to be_nil
    end

    it 'dispatches ask_user nowhere: the tool call gate consumes its decisions' do
      expect(described_class.executor_for('ask_user', enforce: true)).to be_nil
    end

    it 'returns nothing for an action type it does not know' do
      expect(described_class.executor_for('require_approval', enforce: true)).to be_nil
    end
  end
end
