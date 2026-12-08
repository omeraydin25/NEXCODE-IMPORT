# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyPlatform::Policy, feature_category: :security_policy_management do
  let(:v1) { ::Gitlab::PolicyPlatform::V1 }
  let(:create_time) { Time.utc(2026, 1, 2, 3, 4, 5) }
  let(:update_time) { Time.utc(2026, 2, 3, 4, 5, 6) }

  let(:rules) do
    [
      { 'type' => 'setting_validation', 'value' => { 'setting' => 'merge_pipelines_enabled', 'value' => true } },
      { 'type' => 'setting_validation', 'value' => { 'setting' => 'approvals_before_merge', 'value' => 2 } },
      { 'type' => 'custom', 'value' => 'deny contains msg if { false }' }
    ]
  end

  let(:actions) do
    [
      { 'type' => 'require_approval', 'value' => { 'message' => 'Needs sign-off', 'roles' => %w[maintainer] } },
      { 'type' => 'block' }
    ]
  end

  let(:policy_scope) do
    {
      'match_mode' => 'any',
      'compliance_frameworks' => [5],
      'projects' => { 'including' => [1], 'excluding' => [2, { 'type' => 'personal' }, { 'type' => 'archived' }] },
      'groups' => { 'including' => [3], 'excluding' => [] }
    }
  end

  describe '.from_message' do
    let(:message) do
      v1::Policy.new(
        name: 'organizations/org-uuid/policies/policy-uuid',
        display_name: 'Protected merges',
        description: 'Keep merges safe',
        owner_namespace_id: 22,
        trigger_key: 'project.before_settings_update',
        mode: :MODE_ENFORCE,
        lifecycle_state: :LIFECYCLE_STATE_DISABLED,
        rules: rules.map { |rule| Govern::PolicyPlatform::Rule.to_message(rule) },
        actions: actions.map { |action| Govern::PolicyPlatform::Action.to_message(action) },
        policy_scope: Govern::PolicyPlatform::PolicyScope.to_message(policy_scope),
        scope_rego: 'scope rego',
        scope_dimensions: %w[projects groups],
        policy_rego: 'policy rego',
        violation_details: [
          v1::ViolationDetail.new(path: 'approvals_before_merge', expected_json: '{"min":2}'),
          v1::ViolationDetail.new(path: 'reset_approvals_on_push')
        ],
        version: 3,
        etag: '3',
        create_time: ::Google::Protobuf::Timestamp.from_time(create_time),
        update_time: ::Google::Protobuf::Timestamp.from_time(update_time)
      )
    end

    subject(:policy) { described_class.from_message(message) }

    it 'maps every field', :aggregate_failures do
      expect(policy).to have_attributes(
        name: 'organizations/org-uuid/policies/policy-uuid',
        display_name: 'Protected merges',
        description: 'Keep merges safe',
        owner_namespace_id: 22,
        trigger_key: 'project.before_settings_update',
        mode: 'enforce',
        lifecycle_state: 'disabled',
        rules: rules,
        actions: actions,
        policy_scope: policy_scope,
        scope_rego: 'scope rego',
        scope_dimensions: %w[projects groups],
        policy_rego: 'policy rego',
        violation_details: [
          { 'path' => 'approvals_before_merge', 'expected' => { 'min' => 2 } },
          { 'path' => 'reset_approvals_on_push' }
        ],
        version: 3,
        etag: '3',
        create_time: create_time,
        update_time: update_time,
        delete_time: nil
      )
    end

    it 'maps unset optional fields to nil', :aggregate_failures do
      policy = described_class.from_message(v1::Policy.new(name: 'organizations/o/policies/p'))

      expect(policy).to have_attributes(
        description: nil, owner_namespace_id: nil, mode: nil, lifecycle_state: nil, policy_scope: nil,
        scope_rego: nil, policy_rego: nil, rules: [], actions: [], create_time: nil
      )
    end

    it 'keeps an explicit owner_namespace_id of zero apart from an unset one' do
      expect(described_class.from_message(v1::Policy.new(owner_namespace_id: 0)).owner_namespace_id).to eq(0)
    end

    it 'raises EngineError for a rule without a kind' do
      expect { described_class.from_message(v1::Policy.new(rules: [v1::Rule.new])) }
        .to raise_error(Govern::PolicyPlatform::EngineError)
    end

    it 'raises EngineError for a violation detail with unreadable JSON' do
      detail = v1::ViolationDetail.new(path: 'visibility', expected_json: '{not json')

      expect { described_class.from_message(v1::Policy.new(violation_details: [detail])) }
        .to raise_error(Govern::PolicyPlatform::EngineError, /unreadable JSON/)
    end

    it 'raises EngineError for a setting rule without a value' do
      rule = v1::Rule.new(setting_validation: v1::SettingValidation.new(setting: 'visibility'))

      expect { described_class.from_message(v1::Policy.new(rules: [rule])) }
        .to raise_error(Govern::PolicyPlatform::EngineError, /without a value/)
    end
  end

  describe '.to_message' do
    it 'converts the attributes to wire types', :aggregate_failures do
      message = described_class.to_message(
        display_name: 'Protected merges', owner_namespace_id: 22, mode: 'enforce', lifecycle_state: :active,
        rules: rules, actions: actions, policy_scope: policy_scope
      )

      expect(message.display_name).to eq('Protected merges')
      expect(message.owner_namespace_id).to eq(22)
      expect(message.mode).to eq(:MODE_ENFORCE)
      expect(message.lifecycle_state).to eq(:LIFECYCLE_STATE_ACTIVE)
      expect(message.rules.map(&:kind)).to eq(%i[setting_validation setting_validation custom])
      expect(message.rules.first.setting_validation.bool_value).to be(true)
      expect(message.rules[1].setting_validation.int_value).to eq(2)
      expect(message.actions.first).to have_attributes(type: 'require_approval', message: 'Needs sign-off')
      expect(message.policy_scope.match_mode).to eq(:MATCH_MODE_ANY)
      expect(message.policy_scope.projects).to have_attributes(
        including: [1], excluding: [2], exclude_personal: true, exclude_archived: true
      )
    end

    context 'with a setting value' do
      where(:value) { [[true], [false], [0], [3], [''], ['x']] }

      with_them do
        it 'reads back the value it wrote' do
          rule = { 'type' => 'setting_validation', 'value' => { 'setting' => 'visibility', 'value' => value } }

          expect(described_class.from_message(described_class.to_message(rules: [rule])).rules).to eq([rule])
        end
      end
    end

    it 'leaves nil attributes unset' do
      expect(described_class.to_message(owner_namespace_id: nil, description: nil)).not_to have_owner_namespace_id
    end

    it 'leaves an empty policy scope unset' do
      expect(described_class.to_message(policy_scope: {}).policy_scope).to be_nil
    end

    it 'accepts string keys' do
      expect(described_class.to_message('display_name' => 'Named').display_name).to eq('Named')
    end

    where(:attributes) do
      [
        [{ mode: 'bogus' }],
        [{ lifecycle_state: 'bogus' }],
        [{ owner_namespace_id: '12' }],
        [{ owner_namespace_id: 2**63 }],
        [{ policy_scope: { 'match_mode' => 'bogus' } }],
        [{ policy_scope: { 'groups' => { 'including' => [2**63] } } }],
        [{ rules: [{ 'type' => 'setting_validation', 'value' => { 'setting' => 'x', 'value' => 2**63 } }] }]
      ]
    end

    with_them do
      it 'rejects a value the message cannot carry' do
        expect { described_class.to_message(attributes) }.to raise_error(Govern::PolicyPlatform::ValidationError)
      end
    end

    where(:attributes, :message) do
      [
        [{ rules: { 'type' => 'custom', 'value' => 'x' } }, 'rules must be a list'],
        [{ rules: 'custom' }, 'rules must be a list'],
        [{ actions: { 'type' => 'block' } }, 'actions must be a list']
      ]
    end

    with_them do
      it 'rejects rules or actions that are not a list' do
        expect { described_class.to_message(attributes) }
          .to raise_error(Govern::PolicyPlatform::ValidationError, message)
      end
    end

    it 'rejects an attribute outside WRITABLE_ATTRIBUTES' do
      expect { described_class.to_message(name: 'x', version: 2) }
        .to raise_error(Govern::PolicyPlatform::ValidationError, 'Unknown policy attributes: name, version')
    end

    where(:rule) do
      [
        [{ 'type' => 'calendar', 'value' => {} }],
        [{ 'type' => 'environment', 'value' => {} }],
        [{ 'type' => 'setting_validation', 'value' => { 'setting' => 'x', 'value' => 1.5 } }],
        [{ 'type' => 'setting_validation', 'value' => 'x' }],
        [{ 'type' => 'setting_validation', 'value' => { 'value' => true } }],
        [{ 'type' => 'setting_validation', 'value' => { 'setting' => 'x', 'value' => true, 'operator' => 'eq' } }],
        [{ 'type' => 'setting_validation', 'value' => { 'setting' => '', 'value' => true } }],
        [{ 'type' => 'setting_validation', 'value' => { 'setting' => { 'name' => 'x' }, 'value' => true } }],
        [{ 'type' => 'custom', 'value' => { 'rego' => 'x' } }],
        ['custom']
      ]
    end

    with_them do
      it 'rejects a rule the message cannot carry' do
        expect { described_class.to_message(rules: [rule]) }.to raise_error(Govern::PolicyPlatform::ValidationError)
      end
    end

    where(:action) do
      [
        ['block'],
        [['block']],
        [{ 'value' => {} }],
        [{ 'type' => '', 'value' => {} }],
        [{ 'type' => { 'name' => 'block' } }],
        [{ 'type' => 'block', 'value' => 'x' }],
        [{ 'type' => 'block', 'value' => { 'message' => { 'text' => 'x' } } }],
        [{ 'type' => 'require_approval', 'value' => { 'roles' => 'maintainer' } }],
        [{ 'type' => 'require_approval', 'value' => { 'roles' => [1] } }],
        [{ 'type' => 'require_approval', 'value' => { 'approvals_required' => 2 } }]
      ]
    end

    with_them do
      it 'rejects an action the message cannot carry' do
        expect { described_class.to_message(actions: [action]) }
          .to raise_error(Govern::PolicyPlatform::ValidationError)
      end
    end

    context 'with a malformed policy scope' do
      where(:policy_scope) do
        [
          ['projects'],
          [{ 'projects' => [1] }],
          [{ 'groups' => 'x' }],
          [{ 'groups' => { 'including' => ['x'] } }],
          [{ 'compliance_frameworks' => [{ 'id' => 'x' }] }]
        ]
      end

      with_them do
        it 'raises ValidationError' do
          expect { described_class.to_message(policy_scope: policy_scope) }
            .to raise_error(Govern::PolicyPlatform::ValidationError)
        end
      end
    end
  end

  describe '#id' do
    it 'is the UUID that ends the resource name' do
      policy = build(:policy_platform_policy,
        name: 'organizations/0198c0de-0000-7000-8000-000000000001/policies/0198c0de-7a1b-7c2d-8e3f-000000000002')

      expect(policy.id).to eq('0198c0de-7a1b-7c2d-8e3f-000000000002')
    end
  end

  describe 'mode predicates' do
    it 'reflects the mode', :aggregate_failures do
      expect(build(:policy_platform_policy, mode: 'enforce')).to be_mode_enforce
      expect(build(:policy_platform_policy, mode: 'warn')).to be_mode_warn
      expect(build(:policy_platform_policy, mode: 'audit')).not_to be_mode_warn
    end
  end
end
