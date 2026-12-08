# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::Impact::Evaluators, feature_category: :security_policy_management do
  describe '.for' do
    let_it_be(:organization) { create(:organization) }

    let(:setting_rule) do
      { 'type' => 'setting_validation', 'value' => { 'setting' => 'visibility', 'value' => 'private' } }
    end

    def draft(rules)
      Govern::PolicyEngine::Impact::Draft.build(
        organization_id: organization.id, namespace_id: nil, policy_scope: nil, rules: rules,
        trigger_type: 'project.scheduled_settings_drift_check'
      )
    end

    it 'returns the settings evaluator for an unsaved policy of setting_validation rules, saving nothing',
      :aggregate_failures do
      expect(Gitlab::PolicyStore).to receive(:violation_details_for)
        .with(rules: [setting_rule, setting_rule], trigger_type: 'project.scheduled_settings_drift_check')
        .and_call_original

      expect(described_class.for(draft([setting_rule, setting_rule]))).to be_a(described_class::Settings)
      expect(Govern::Policy.count).to eq(0)
    end

    it 'reads the stored violation details of a saved policy without asking the store' do
      policy = build_stubbed(:govern_policy, rules: [setting_rule],
        violation_details: [{ 'path' => 'project.settings.visibility', 'expected' => 'private' }])

      expect(Gitlab::PolicyStore).not_to receive(:violation_details_for)

      expect(described_class.for(policy)).to be_a(described_class::Settings)
    end

    it 'returns nil for a rule kind without a host-side evaluator' do
      expect(described_class.for(draft([{ 'type' => 'custom', 'value' => 'package governance' }]))).to be_nil
    end

    it 'returns nil for a rule set that mixes kinds' do
      expect(described_class.for(draft([setting_rule, { 'type' => 'custom', 'value' => 'package governance' }])))
        .to be_nil
    end

    it 'raises the store refusal when a setting_validation rule does not validate' do
      expect { described_class.for(draft([{ 'type' => 'setting_validation', 'value' => { 'value' => true } }])) }
        .to raise_error(Gitlab::PolicyStore::ValidationError)
    end

    it 'raises the store refusal for a draft without a trigger' do
      expect { described_class.for(draft([setting_rule]).tap { |policy| policy.trigger_type = nil }) }
        .to raise_error(Gitlab::PolicyStore::ValidationError, /trigger_type/)
    end

    it 'returns nil and tracks the error when the engine cannot validate the rules' do
      allow(Gitlab::PolicyStore).to receive(:violation_details_for).and_raise(Gitlab::PolicyStore::EngineError)

      expect(::Gitlab::ErrorTracking).to receive(:track_exception)
        .with(an_instance_of(Gitlab::PolicyStore::EngineError), policy_id: nil)

      expect(described_class.for(draft([setting_rule]))).to be_nil
    end

    it 'returns nil for a rule that is not an object' do
      expect(described_class.for(draft(['package governance']))).to be_nil
    end
  end

  describe '.unsupported_reason' do
    let(:setting_rule) { { 'type' => 'setting_validation', 'value' => { 'setting' => 'visibility' } } }
    let(:custom_rule) { { 'type' => 'custom', 'value' => 'package governance' } }

    it 'is nil for a rule set an evaluator serves' do
      expect(described_class.unsupported_reason([setting_rule, setting_rule])).to be_nil
    end

    it 'names a kind without a host-side evaluator' do
      expect(described_class.unsupported_reason([custom_rule])).to eq(:unsupported_rule_type)
    end

    it 'names a set that mixes kinds, even when one of them has an evaluator' do
      expect(described_class.unsupported_reason([setting_rule, custom_rule])).to eq(:mixed_rule_types)
    end

    it 'treats a rule that is not an object as a kind of its own' do
      expect(described_class.unsupported_reason(['package governance'])).to eq(:unsupported_rule_type)
    end
  end
end
