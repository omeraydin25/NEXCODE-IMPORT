# frozen_string_literal: true

require "spec_helper"

RSpec.describe Gitlab::PolicyStore::Ports::PolicyRepository do
  describe "MAX_COMPILED_RULES_BYTES" do
    # The examples that stub this constant live in shared examples only ee/spec runs now,
    # so without an assertion here, changing it leaves this suite green while
    # doc/api/policy_store.md keeps promising 65536.
    it "holds the figure the API documentation promises callers" do
      expect(described_class::MAX_COMPILED_RULES_BYTES).to eq(65_536)
    end
  end

  describe "MAX_ACTIVE_POLICIES_PER_TRIGGER" do
    it "holds the figure the API documentation promises callers" do
      expect(described_class::MAX_ACTIVE_POLICIES_PER_TRIGGER).to eq(100)
    end

    it "fits in one page, since the limit check counts a single page" do
      expect(described_class::MAX_ACTIVE_POLICIES_PER_TRIGGER).to be <= described_class::MAX_PER_PAGE
    end
  end

  describe "MAX_OFFSET" do
    it "holds the figure that bounds the query, independent of the service layer" do
      expect(described_class::MAX_OFFSET).to eq(100_000)
    end
  end

  describe "#validate_action_triggers!" do
    let(:repository) { Class.new(described_class) { public :validate_action_triggers! }.new }

    subject(:validate) { repository.validate_action_triggers!(trigger_type: trigger_type, actions: actions) }

    context "with the tool call trigger" do
      let(:trigger_type) { 'ai_agent.before_tool_call' }

      context "with block and ask_user actions" do
        let(:actions) { [{ 'type' => 'block' }, { type: 'ask_user' }] }

        it { expect { validate }.not_to raise_error }
      end

      context "with any other action" do
        let(:actions) { [{ 'type' => 'block' }, { 'type' => 'set_setting' }] }

        it "names the refused action and the trigger" do
          expect { validate }.to raise_error(Gitlab::PolicyStore::ValidationError,
            'action type set_setting cannot be used with trigger_type ai_agent.before_tool_call')
        end
      end
    end

    context "with another trigger" do
      let(:trigger_type) { 'project.before_settings_update' }

      context "with an ask_user action" do
        let(:actions) { [{ 'type' => 'ask_user' }] }

        it "requires the tool call trigger" do
          expect { validate }.to raise_error(Gitlab::PolicyStore::ValidationError,
            'action type ask_user requires trigger_type ai_agent.before_tool_call')
        end
      end

      context "with other actions" do
        let(:actions) { [{ 'type' => 'block' }, { 'type' => 'set_setting' }] }

        it { expect { validate }.not_to raise_error }
      end
    end
  end

  describe "#validate_rule_triggers!" do
    let(:repository) { Class.new(described_class) { public :validate_rule_triggers! }.new }

    subject(:validate) { repository.validate_rule_triggers!(trigger_type: trigger_type, rules: rules) }

    context "with the tool call trigger" do
      let(:trigger_type) { 'ai_agent.before_tool_call' }

      context "with custom and ai_tool_call_control rules" do
        let(:rules) { [{ 'type' => 'custom' }, { type: 'ai_tool_call_control' }] }

        it { expect { validate }.not_to raise_error }
      end

      %w[environment calendar setting_validation].each do |rule_type|
        context "with a #{rule_type} rule" do
          let(:rules) { [{ 'type' => 'ai_tool_call_control' }, { 'type' => rule_type }] }

          it "names the refused rule and the trigger" do
            expect { validate }.to raise_error(Gitlab::PolicyStore::ValidationError,
              "rule type #{rule_type} cannot be used with trigger_type ai_agent.before_tool_call")
          end
        end
      end
    end

    context "with another trigger" do
      let(:trigger_type) { 'project.before_settings_update' }

      context "with an ai_tool_call_control rule" do
        let(:rules) { [{ 'type' => 'custom' }, { 'type' => 'ai_tool_call_control' }] }

        it "requires the tool call trigger" do
          expect { validate }.to raise_error(Gitlab::PolicyStore::ValidationError,
            'rule type ai_tool_call_control requires trigger_type ai_agent.before_tool_call')
        end
      end

      context "with other rules" do
        let(:rules) { [{ 'type' => 'environment' }, { 'type' => 'setting_validation' }] }

        it { expect { validate }.not_to raise_error }
      end
    end
  end

  describe "#validate_trigger_mode!" do
    let(:repository) { Class.new(described_class) { public :validate_trigger_mode! }.new }

    it "accepts a tool call policy in enforce mode" do
      expect { repository.validate_trigger_mode!(trigger_type: 'ai_agent.before_tool_call', mode: 'enforce') }
        .not_to raise_error
    end

    it "refuses a tool call policy in any other mode" do
      expect { repository.validate_trigger_mode!(trigger_type: 'ai_agent.before_tool_call', mode: 'audit') }
        .to raise_error(Gitlab::PolicyStore::ValidationError,
          'trigger_type ai_agent.before_tool_call requires mode enforce')
    end

    it "refuses a tool call policy with no mode, since it defaults to warn" do
      expect { repository.validate_trigger_mode!(trigger_type: 'ai_agent.before_tool_call') }
        .to raise_error(Gitlab::PolicyStore::ValidationError,
          'trigger_type ai_agent.before_tool_call requires mode enforce')
    end

    it "leaves other triggers in any mode" do
      expect { repository.validate_trigger_mode!(trigger_type: 'project.before_settings_update', mode: 'warn') }
        .not_to raise_error
    end
  end
end
