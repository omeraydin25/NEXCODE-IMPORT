# frozen_string_literal: true

require "spec_helper"

RSpec.describe Gitlab::PolicyStore::Actions do
  describe "::WRITE_ACTIONS" do
    it "names only the actions that write state back" do
      expect(described_class::WRITE_ACTIONS).to eq(['set_setting'])
    end
  end

  describe "::TOOL_CALL_TRIGGER_ACTIONS" do
    it "names the only actions the tool call trigger accepts" do
      expect(described_class::TOOL_CALL_TRIGGER_ACTIONS).to eq(%w[block ask_user])
    end
  end

  describe "::ALL" do
    it "enumerates the actions a policy can take" do
      expect(described_class::ALL).to eq(
        [
          { id: 'block', name: 'Block' },
          { id: 'require_approval', name: 'Require approval' },
          { id: 'set_setting', name: 'Set project setting' },
          { id: 'log_audit_trail', name: 'Log audit trail' },
          { id: 'ask_user', name: 'Ask user' }
        ]
      )
    end

    it "is frozen down to each action, so no caller can mutate the catalogue" do
      expect(described_class::ALL).to be_frozen
      expect(described_class::ALL).to all(be_frozen)
    end
  end
end
