# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyPlatform::Vocabulary, feature_category: :security_policy_management do
  def enum_names(enum, prefix)
    enum.descriptor.sort_by(&:last).map { |name, _| name.to_s.delete_prefix(prefix) } - ['UNSPECIFIED']
  end

  describe 'enum-pinned constants' do
    where(:enum, :prefix, :namespace, :constant_prefix, :types) do
      v1 = ::Gitlab::PolicyPlatform::V1
      vocabulary = described_class

      [
        [v1::Mode, 'MODE_', vocabulary, 'MODE_', vocabulary::MODES],
        [v1::LifecycleState, 'LIFECYCLE_STATE_', vocabulary, 'LIFECYCLE_STATE_', vocabulary::LIFECYCLE_STATES],
        [v1::TriggerType, 'TRIGGER_TYPE_', vocabulary::Triggers, '', vocabulary::Triggers::TYPES],
        [v1::ActionType, 'ACTION_TYPE_', vocabulary::Actions, '', vocabulary::Actions::TYPES],
        [v1::RuleType, 'RULE_TYPE_', vocabulary::Rules, '', vocabulary::Rules::TYPES],
        [v1::RoleType, 'ROLE_TYPE_', vocabulary::Roles, '', vocabulary::Roles::TYPES]
      ]
    end

    with_them do
      it 'names one constant per enum value, in enum order' do
        constants = enum_names(enum, prefix).map { |name| namespace.const_get("#{constant_prefix}#{name}", false) }

        expect(types).to eq(constants)
      end
    end
  end

  describe 'Triggers' do
    subject(:triggers) { described_class::Triggers }

    it 'draws the gate and namespace-scoped types from the platform triggers', :aggregate_failures do
      expect(triggers::TYPES).to include(*triggers::GATE_TYPES, *triggers::NAMESPACE_SCOPED_TYPES)
      expect(triggers::GATE_TYPES).to include(*triggers::DEPLOYMENT_TYPES)
    end

    describe '.gate?' do
      where(:type, :gate) do
        [
          ['deployment_requested', true],
          ['project.before_settings_update', true],
          ['project.after_create', false],
          ['project.scheduled_settings_drift_check', false],
          ['nonsense', false]
        ]
      end

      with_them do
        it { expect(triggers.gate?(type)).to eq(gate) }
      end
    end
  end
end
