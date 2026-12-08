# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Govern::PolicyEngine::DecidedPolicy, feature_category: :security_policy_management do
  let(:trigger) { 'project.before_settings_update' }

  let(:source) do
    { id: 7, organization_id: 3, name: 'Handed', namespace_id: 22, version: 2, mode: 'enforce',
      actions: [{ 'type' => 'block' }], violation_details: [{ path: 'project.settings.a', expected: false }] }
  end

  describe '.from_decision' do
    it 'takes every fact from the handed policy when the decision carries none' do
      policy = described_class.from_decision({ policy_id: 7 }, source: source, trigger_type: trigger)

      expect(policy).to have_attributes(id: 7, organization_id: 3, name: 'Handed', mode: 'enforce', version: 2,
        namespace_id: 22, trigger_type: trigger, action_types: ['block'],
        violation_details: [{ 'path' => 'project.settings.a', 'expected' => false }])
    end

    it 'prefers each fact the decision carries' do
      policy = described_class.from_decision({ policy_id: 7, name: 'Forwarded', mode: 'warn' }, source: source,
        trigger_type: trigger)

      expect(policy).to have_attributes(name: 'Forwarded', mode: 'warn', version: 2)
    end

    it 'takes the violation details from the decision, string keyed, when it carries them' do
      decision = { policy_id: 7, violation_details: [{ path: 'project.settings.b', expected: false }] }

      policy = described_class.from_decision(decision, source: source, trigger_type: trigger)

      expect(policy.violation_details).to eq([{ 'path' => 'project.settings.b', 'expected' => false }])
    end

    it 'takes the evaluated values the decision laid over the declared ones' do
      source = self.source.merge(violation_details: [{ path: 'project.settings.squash_option', expected: 'never' }])
      decision = { policy_id: 7, violation_details: [{ path: 'project.settings.squash_option', expected: 'always' }] }

      policy = described_class.from_decision(decision, source: source, trigger_type: trigger)

      expect(policy.violation_details).to eq([{ 'path' => 'project.settings.squash_option', 'expected' => 'always' }])
    end

    it 'takes empty violation details from the decision over the handed ones' do
      policy = described_class.from_decision({ policy_id: 7, violation_details: [] }, source: source,
        trigger_type: trigger)

      expect(policy.violation_details).to eq([])
    end

    it 'takes the handed violation details, string keyed, when the decision carries none, and keeps nil as unknown',
      :aggregate_failures do
      with_details = described_class.from_decision({ policy_id: 7 },
        source: source.merge(violation_details: [{ path: 'p', expected: false }]), trigger_type: trigger)
      without = described_class.from_decision({ policy_id: 7 },
        source: source.merge(violation_details: nil), trigger_type: trigger)

      expect(with_details.violation_details).to eq([{ 'path' => 'p', 'expected' => false }])
      expect(without.violation_details).to be_nil
    end

    it 'takes the action types from the decision when it carries them, even when empty' do
      policy = described_class.from_decision({ policy_id: 7, configured_action_types: [] }, source: source,
        trigger_type: trigger)

      expect(policy.action_types).to eq([])
    end

    it 'names the type of each handed action, in order, when the decision carries no action types' do
      policy = described_class.from_decision({ policy_id: 7 },
        source: source.merge(actions: [{ 'type' => 'set_setting' }, { 'type' => 'log_audit_trail' }]),
        trigger_type: trigger)

      expect(policy.action_types).to eq(%w[set_setting log_audit_trail])
    end

    it 'keeps a forwarded nil namespace, which means organization-wide' do
      policy = described_class.from_decision({ policy_id: 7, namespace_id: nil }, source: source, trigger_type: trigger)

      expect(policy.namespace_id).to be_nil
    end

    it 'ignores a forwarded nil on every fact but the namespace' do
      policy = described_class.from_decision(
        { policy_id: 7, mode: nil, version: nil, violation_details: nil, configured_action_types: nil },
        source: source, trigger_type: trigger)

      expect(policy).to have_attributes(mode: 'enforce', version: 2, action_types: ['block'],
        violation_details: [{ 'path' => 'project.settings.a', 'expected' => false }])
    end
  end

  describe '.new' do
    it 'leaves the violation details unknown and the action types empty when none are given' do
      policy = described_class.new(id: 7, organization_id: 3, name: 'Handed', mode: 'enforce', version: 1,
        namespace_id: nil, trigger_type: trigger)

      expect(policy).to have_attributes(violation_details: nil, action_types: [])
    end
  end

  describe 'mode predicates' do
    it 'answers from the mode' do
      policy = described_class.from_decision({ policy_id: 7 }, source: source, trigger_type: trigger)

      expect([policy.mode_enforce?, policy.mode_warn?, policy.mode_audit?]).to eq([true, false, false])
    end
  end
end
