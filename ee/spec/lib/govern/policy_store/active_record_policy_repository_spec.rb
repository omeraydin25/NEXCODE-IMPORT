# frozen_string_literal: true

require 'spec_helper'
require Rails.root.join('gems/gitlab-policy-store/spec/support/shared_examples/policy_repository_shared_examples')

# rubocop:disable Rails/SaveBang -- repository is the policy store port, not ActiveRecord; it has no create!
RSpec.describe Govern::PolicyStore::ActiveRecordPolicyRepository, feature_category: :security_policy_management do
  subject(:repository) { described_class.new }

  let_it_be(:group) { create(:group) }
  let_it_be(:other_organization) { create(:organization) }

  let(:organization_id) { group.organization_id }
  let(:broken_rule) do
    { 'type' => 'custom', 'value' => "package governance\n\nviolation contains {\"msg\": \"x\" if {" }
  end

  # The overrides belong in the block, not alongside it: a `let` inside the shared
  # example defines it on the nested group and would otherwise shadow ours.
  it_behaves_like 'a policy repository' do
    let(:namespace_id) { group.id }
    let(:other_organization_id) { other_organization.id }
    let(:trigger_type) { 'project.before_settings_update' }
    let(:other_trigger_type) { 'project.after_create' }
  end

  describe 'a policy stored before its violation details were derived' do
    let(:rule) { { 'type' => 'setting_validation', 'value' => { 'setting' => 'visibility', 'value' => 'private' } } }
    let(:policy) do
      repository.create(
        organization_id: organization_id, name: 'Settings policy', trigger_type: 'project.before_settings_update',
        rules: [rule]
      )
    end

    before do
      Govern::Policy.find(policy.id).update_column(:violation_details, nil)
    end

    it 'reads them as nil' do
      expect(repository.find(policy.id).violation_details).to be_nil
    end

    it 'derives them on the next update, even one that leaves the rules alone' do
      expect(repository.update(policy.id, name: 'Renamed policy').violation_details)
        .to eq([{ path: 'project.settings.visibility', expected: 'private' }])
    end

    it 'still applies an update when the stored rules no longer validate, leaving them underived',
      :aggregate_failures do
      Govern::Policy.find(policy.id).update_column(:rules, [broken_rule.merge('rego' => broken_rule['value'])])

      expect(Gitlab::ErrorTracking).not_to receive(:track_exception)

      updated = repository.update(policy.id, name: 'Renamed policy')

      expect(updated.name).to eq('Renamed policy')
      expect(updated.violation_details).to be_nil
    end

    it 'still applies a rename when the engine faults while deriving them, leaving them underived',
      :aggregate_failures do
      error = Gitlab::PolicyStore::EngineError.new('engine fault')
      allow(Gitlab::PolicyStore::RegoValidator).to receive(:check!).and_raise(error)
      expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error, policy_id: policy.id)

      updated = repository.update(policy.id, name: 'Renamed policy')

      expect(updated.name).to eq('Renamed policy')
      expect(updated.violation_details).to be_nil
    end

    it 'refuses replacement rules the trigger schema refuses' do
      refused_rule = rule.merge('value' => { 'setting' => 'visibility', 'value' => 'secret' })

      expect { repository.update(policy.id, rules: [refused_rule]) }
        .to raise_error(Gitlab::PolicyStore::ValidationError, /\Arules\[0\] is invalid/)
    end

    it 'refuses a trigger change whose schema refuses the stored rules' do
      expect { repository.update(policy.id, trigger_type: 'deployment_requested') }
        .to raise_error(Gitlab::PolicyStore::ValidationError, /\Arules\[0\] is invalid/)
    end
  end

  describe 'a writing policy stored before its demands had to be declared' do
    let(:rule) do
      {
        'type' => 'custom',
        'value' => "package governance\n\nviolation contains {\"msg\": \"m\", \"details\": " \
          "{\"path\": \"project.settings.squash_option\", \"expected\": input.want}} if input.a\n"
      }
    end

    let(:policy) do
      repository.create(
        organization_id: organization_id, name: 'Squash policy', trigger_type: 'project.before_settings_update',
        rules: [rule]
      )
    end

    before do
      Govern::Policy.find(policy.id).update_columns(actions: [{ 'type' => 'set_setting' }], violation_details: nil)
    end

    it 'still applies a rename, leaving its demands undeclared', :aggregate_failures do
      updated = repository.update(policy.id, name: 'Renamed policy')

      expect(updated.name).to eq('Renamed policy')
      expect(updated.violation_details).to be_nil
    end

    it 'refuses replacement rules that still do not declare their demands' do
      expect { repository.update(policy.id, rules: [rule.merge('value' => "#{rule['value']}# changed\n")]) }
        .to raise_error(Gitlab::PolicyStore::ValidationError, /path and expected value as constants/)
    end
  end

  # Pins the ordering: the port must reject before ActiveRecord's own phrasing can win,
  # because callers surface these messages verbatim.
  describe 'validation messages' do
    let(:valid_attributes) do
      { organization_id: organization_id, name: 'Message policy', trigger_type: 'deployment_requested' }
    end

    def creation_message_from(attributes)
      repository.create(attributes)

      nil
    rescue ::Gitlab::PolicyStore::ValidationError => error
      error.message
    end

    def update_message_from(attributes)
      created = repository.create(valid_attributes)
      repository.update(created.id, attributes)

      nil
    rescue ::Gitlab::PolicyStore::ValidationError => error
      error.message
    end

    def self.length_message(attribute)
      limit = ::Gitlab::PolicyStore::Ports::PolicyRepository::TEXT_LIMITS[attribute]

      "#{attribute} exceeds maximum length of #{limit} characters"
    end

    def self.vocabulary_message(attribute, permitted)
      "#{attribute} must be one of: #{permitted.join(', ')} (got \"bogus\")"
    end

    {
      'a name over the length limit' => [
        { name: 'a' * 256 }, length_message(:name)
      ],
      'a description over the length limit' => [
        { description: 'a' * 4097 }, length_message(:description)
      ],
      'a name of only whitespace' => [
        { name: '   ' }, 'Missing required attributes: name'
      ],
      'a nulled trigger type' => [
        { trigger_type: nil }, 'Missing required attributes: trigger_type'
      ],
      'a nulled rules array' => [
        { rules: nil }, 'Attributes cannot be null: rules'
      ],
      'a mode outside the vocabulary' => [
        { mode: 'bogus' },
        vocabulary_message(:mode, ::Gitlab::PolicyStore::Ports::PolicyRepository::MODES)
      ],
      'a lifecycle_state outside the vocabulary' => [
        { lifecycle_state: 'bogus' },
        vocabulary_message(:lifecycle_state, ::Gitlab::PolicyStore::Ports::PolicyRepository::LIFECYCLE_STATES)
      ],
      'a trigger_type outside the vocabulary' => [
        { trigger_type: 'bogus' },
        vocabulary_message(:trigger_type, ::Gitlab::PolicyStore::Triggers::TYPES)
      ]
    }.each do |rejected_case, (invalid_attribute, expected_message)|
      it "rejects #{rejected_case} on create with the port's message" do
        expect(creation_message_from(valid_attributes.merge(invalid_attribute))).to eq(expected_message)
      end

      it "rejects #{rejected_case} on update with the port's message" do
        expect(update_message_from(invalid_attribute)).to eq(expected_message)
      end
    end

    it 'lists every missing required attribute at once' do
      expect(creation_message_from({})).to eq('Missing required attributes: organization_id, name, trigger_type')
    end
  end

  describe '#create' do
    let(:create_attributes) do
      { organization_id: organization_id, namespace_id: group.id, name: 'Adapter policy',
        trigger_type: 'project.before_settings_update' }
    end

    it 'rejects an over-limit name before the scope reaches the transpiler' do
      expect(Gitlab::PolicyStore::ScopeTranspiler).not_to receive(:new)

      over_limit = create_attributes.merge(
        name: 'n' * (Gitlab::PolicyStore::Ports::PolicyRepository::TEXT_LIMITS[:name] + 1),
        policy_scope: { 'projects' => { 'including' => [{ 'id' => 1 }] } }
      )

      expect { repository.create(over_limit) }
        .to raise_error(Gitlab::PolicyStore::ValidationError, /name exceeds maximum length/)
    end

    context 'with a tool call rule' do
      let(:command_rule) do
        { 'type' => 'ai_tool_call_control',
          'value' => { 'target' => 'command', 'blocked_patterns' => ['npm publish'] } }
      end

      it 'creates it under the tool call trigger' do
        policy = repository.create(create_attributes.merge(trigger_type: 'ai_agent.before_tool_call',
          mode: 'enforce', rules: [command_rule]))

        expect(policy.rules.first['type']).to eq('ai_tool_call_control')
      end

      it 'raises ValidationError under any other trigger' do
        expect { repository.create(create_attributes.merge(rules: [command_rule])) }
          .to raise_error(Gitlab::PolicyStore::ValidationError,
            'rule type ai_tool_call_control requires trigger_type ai_agent.before_tool_call')
      end

      it 'raises ValidationError when the tool call trigger also carries a rule it cannot evaluate' do
        environment_rule = { 'type' => 'environment', 'value' => { 'tiers' => ['production'] } }

        expect do
          repository.create(create_attributes.merge(trigger_type: 'ai_agent.before_tool_call',
            mode: 'enforce', rules: [command_rule, environment_rule]))
        end.to raise_error(Gitlab::PolicyStore::ValidationError,
          'rule type environment cannot be used with trigger_type ai_agent.before_tool_call')
      end

      it 'raises ValidationError for a pattern over the engine regex size limit, naming the field and pattern' do
        oversized_rule = { 'type' => 'ai_tool_call_control',
                           'value' => { 'target' => 'command', 'blocked_patterns' => ['\\w{5}'] } }

        expect do
          repository.create(create_attributes.merge(trigger_type: 'ai_agent.before_tool_call',
            mode: 'enforce', rules: [oversized_rule]))
        end.to raise_error(Gitlab::PolicyStore::ValidationError,
          %(rule 0: pattern in blocked_patterns is over the policy engine's compiled regex size limit: "\\\\w{5}"))
      end
    end

    context 'with an ask_user action' do
      let(:ask_user_action) { { 'type' => 'ask_user', 'value' => { 'message' => 'Confirm before publishing' } } }

      it 'creates it under the tool call trigger' do
        policy = repository.create(create_attributes.merge(trigger_type: 'ai_agent.before_tool_call',
          mode: 'enforce', actions: [ask_user_action]))

        expect(policy.actions.first['type']).to eq('ask_user')
      end

      it 'raises ValidationError under any other trigger' do
        expect { repository.create(create_attributes.merge(actions: [ask_user_action])) }
          .to raise_error(Gitlab::PolicyStore::ValidationError,
            'action type ask_user requires trigger_type ai_agent.before_tool_call')
      end
    end

    it 'raises ValidationError when a tool call policy omits the mode, which defaults to warn' do
      expect do
        repository.create(create_attributes.merge(trigger_type: 'ai_agent.before_tool_call',
          actions: [{ 'type' => 'block' }]))
      end.to raise_error(Gitlab::PolicyStore::ValidationError,
        'trigger_type ai_agent.before_tool_call requires mode enforce')
    end

    it 'raises ValidationError when a tool call policy is not in enforce mode' do
      expect do
        repository.create(create_attributes.merge(trigger_type: 'ai_agent.before_tool_call', mode: 'audit',
          actions: [{ 'type' => 'block' }]))
      end.to raise_error(Gitlab::PolicyStore::ValidationError,
        'trigger_type ai_agent.before_tool_call requires mode enforce')
    end

    it 'raises ValidationError when a tool call policy takes an action other than block or ask_user' do
      expect do
        repository.create(create_attributes.merge(trigger_type: 'ai_agent.before_tool_call',
          actions: [{ 'type' => 'block' }, { 'type' => 'set_setting' }]))
      end.to raise_error(Gitlab::PolicyStore::ValidationError,
        'action type set_setting cannot be used with trigger_type ai_agent.before_tool_call')
    end

    it 'raises ValidationError when the organization does not own the namespace' do
      expect { repository.create(create_attributes.merge(organization_id: other_organization.id)) }
        .to raise_error(Gitlab::PolicyStore::ValidationError, /must match the owning namespace's organization/)
    end

    it 'raises ValidationError when validations fail' do
      repository.create(create_attributes)

      expect { repository.create(create_attributes) }
        .to raise_error(Gitlab::PolicyStore::ValidationError, /Name has already been taken/)
    end

    it 'raises ValidationError for unknown enum values' do
      expect { repository.create(create_attributes.merge(trigger_type: 'bogus')) }
        .to raise_error(Gitlab::PolicyStore::ValidationError,
          /trigger_type must be one of: deployment_requested, environment_advanced, deployment_promoted.*bogus/)
    end

    it 'raises ValidationError for an approval role outside the vocabulary' do
      action = { 'type' => 'require_approval', 'value' => { 'roles' => %w[bogus] } }

      expect { repository.create(create_attributes.merge(actions: [action])) }
        .to raise_error(Gitlab::PolicyStore::ValidationError, 'action 0: invalid roles: bogus')
    end

    it 'raises ValidationError for a GitLab role on a deployment trigger' do
      action = { 'type' => 'require_approval', 'value' => { 'roles' => %w[developer] } }

      organization_wide_deployment = create_attributes.merge(namespace_id: nil, trigger_type: 'deployment_requested')

      expect { repository.create(organization_wide_deployment.merge(actions: [action])) }
        .to raise_error(Gitlab::PolicyStore::ValidationError,
          'action 0: GitLab roles (developer) cannot be used with deployment triggers, use CD roles instead')
    end

    it 'returns copies of structured data, not references into the record' do
      policy = repository.create(create_attributes.merge(actions: [{ 'type' => 'require_approval' }]))
      policy.actions.first['injected'] = true

      expect(repository.find(policy.id).actions.first).not_to have_key('injected')
    end

    it 'persists scope_dimensions in the jsonb column, recoverable across a fresh find' do
      created = repository.create(create_attributes.merge(policy_scope: { compliance_frameworks: [{ id: 5 }] }))

      expect(repository.find(created.id).scope_dimensions).to eq(['compliance_frameworks'])
    end

    it 'translates the duplicate-name race the unique index loses to' do
      repository.create(create_attributes)
      allow_next_instance_of(Govern::Policy) do |policy|
        allow(policy).to receive(:valid?).and_return(true)
      end

      expect { repository.create(create_attributes) }
        .to raise_error(Gitlab::PolicyStore::ValidationError, 'Name has already been taken')
    end

    context 'when the database raises RecordNotUnique for the name constraint' do
      let(:constraint_error) do
        ActiveRecord::RecordNotUnique.new(
          'PG::UniqueViolation: ERROR: duplicate key value violates unique constraint ' \
            '"unique_govern_policies_org_namespace_and_name"'
        )
      end

      it 'translates the constraint violation to a friendly validation error' do
        allow_next_instance_of(Govern::Policy) do |policy|
          allow(policy).to receive(:save).and_raise(constraint_error)
        end

        expect { repository.create(create_attributes) }
          .to raise_error(Gitlab::PolicyStore::ValidationError, 'Name has already been taken')
      end
    end

    context 'when the database raises RecordNotUnique for the legacy name constraint' do
      let(:legacy_constraint_error) do
        ActiveRecord::RecordNotUnique.new(
          'PG::UniqueViolation: ERROR: duplicate key value violates unique constraint ' \
            '"unique_govern_policies_organization_id_and_name"'
        )
      end

      it 'translates the legacy constraint violation to a friendly validation error' do
        allow_next_instance_of(Govern::Policy) do |policy|
          allow(policy).to receive(:save).and_raise(legacy_constraint_error)
        end

        expect { repository.create(create_attributes) }
          .to raise_error(Gitlab::PolicyStore::ValidationError, 'Name has already been taken')
      end
    end

    context 'when the database raises RecordNotUnique for an unrelated constraint' do
      let(:other_constraint_error) do
        ActiveRecord::RecordNotUnique.new(
          'PG::UniqueViolation: ERROR: duplicate key value violates unique constraint ' \
            '"some_other_constraint"'
        )
      end

      it 're-raises the original exception' do
        allow_next_instance_of(Govern::Policy) do |policy|
          allow(policy).to receive(:save).and_raise(other_constraint_error)
        end

        expect { repository.create(create_attributes) }
          .to raise_error(ActiveRecord::RecordNotUnique)
      end
    end

    it 'inserts no row when a rule does not parse', :aggregate_failures do
      expect { repository.create(create_attributes.merge(rules: [broken_rule])) }
        .to raise_error(Gitlab::PolicyStore::ValidationError, /\Arules\[0\] is invalid/)

      expect(Govern::Policy.where(name: 'Adapter policy')).to be_empty
    end

    it 'raises EngineError when the merged module does not parse', :aggregate_failures do
      allow_next_instance_of(Gitlab::PolicyStore::RuleProgramMerger) do |merger|
        allow(merger).to receive(:merge).and_return("package governance\n\nviolation contains {\n")
      end
      rules = [{ 'type' => 'environment', 'value' => { 'tiers' => ['production'] } }]

      expect { repository.create(create_attributes.merge(rules: rules)) }
        .to raise_error(Gitlab::PolicyStore::EngineError, /\Apolicy_merged_program is invalid/)

      expect(Govern::Policy.where(name: 'Adapter policy')).to be_empty
    end
  end

  describe '#list' do
    it 'clamps an oversized offset before it reaches the query, rather than scanning past it' do
      requested_offset = described_class::MAX_OFFSET + 12_345

      recorder = ActiveRecord::QueryRecorder.new do
        repository.list(organization_id: organization_id, offset: requested_offset)
      end

      expect(recorder.log.join).to include("OFFSET #{described_class::MAX_OFFSET} ")
      expect(recorder.log.join).not_to include("OFFSET #{requested_offset} ")
    end
  end

  describe '#update' do
    let(:policy) do
      repository.create(organization_id: organization_id, namespace_id: group.id,
        name: 'Update policy', trigger_type: 'project.before_settings_update')
    end

    it 'rejects an over-limit name before the scope reaches the transpiler' do
      scoped = repository.create(organization_id: organization_id, name: 'Renameable',
        trigger_type: 'deployment_requested',
        policy_scope: { 'projects' => { 'including' => [{ 'id' => 1 }] } })

      expect(Gitlab::PolicyStore::ScopeTranspiler).not_to receive(:new)

      over_limit_name = 'n' * (Gitlab::PolicyStore::Ports::PolicyRepository::TEXT_LIMITS[:name] + 1)

      expect { repository.update(scoped.id, name: over_limit_name) }
        .to raise_error(Gitlab::PolicyStore::ValidationError, /name exceeds maximum length/)
    end

    it 'raises ValidationError for unknown enum values' do
      expect { repository.update(policy.id, { mode: 'bogus' }) }
        .to raise_error(Gitlab::PolicyStore::ValidationError, /mode must be one of: audit, warn, enforce.*bogus/)
    end

    it 'raises ValidationError for an approval role outside the vocabulary' do
      action = { 'type' => 'require_approval', 'value' => { 'roles' => %w[bogus] } }

      expect { repository.update(policy.id, { actions: [action] }) }
        .to raise_error(Gitlab::PolicyStore::ValidationError, 'action 0: invalid roles: bogus')
    end

    # Rows carrying roles their trigger disallows predate the check, and must stay editable.
    context 'with a stored GitLab role on a deployment trigger' do
      let(:stored_policy) do
        create(:govern_policy, :without_namespace, organization: group.organization,
          trigger_type: :deployment_requested,
          actions: [{ 'type' => 'require_approval', 'value' => { 'roles' => %w[developer] } }])
      end

      it 'leaves an edit that touches neither actions nor the trigger alone' do
        expect(repository.update(stored_policy.id, { name: 'Renamed policy' }).name).to eq('Renamed policy')
      end

      it 'raises ValidationError when the trigger moves to another deployment trigger' do
        expect { repository.update(stored_policy.id, { trigger_type: 'deployment_promoted' }) }
          .to raise_error(Gitlab::PolicyStore::ValidationError,
            'action 0: GitLab roles (developer) cannot be used with deployment triggers, use CD roles instead')
      end

      it 'accepts the trigger moving off deployment triggers, which makes the stored role allowed',
        :aggregate_failures do
        updated = repository.update(stored_policy.id, { trigger_type: 'project.before_settings_update' })

        expect(updated.trigger_type).to eq('project.before_settings_update')
        expect(updated.actions).to eq(stored_policy.actions)
      end
    end

    # The mirror case: the stored combination is legal, and stays legal only while the trigger does.
    context 'with a stored CD role on a deployment trigger' do
      let(:stored_policy) do
        create(:govern_policy, :without_namespace, organization: group.organization,
          trigger_type: :deployment_requested,
          actions: [{ 'type' => 'require_approval', 'value' => { 'roles' => %w[release_manager] } }])
      end

      it 'checks an actions-only edit against the stored deployment trigger' do
        actions = [{ 'type' => 'require_approval', 'value' => { 'roles' => %w[release_manager deployment_observer] } }]

        expect(repository.update(stored_policy.id, { actions: actions }).actions).to eq(actions)
      end

      it 'raises ValidationError when the trigger moves off deployment triggers' do
        expect { repository.update(stored_policy.id, { trigger_type: 'project.before_settings_update' }) }
          .to raise_error(Gitlab::PolicyStore::ValidationError,
            'action 0: CD roles (release_manager) can only be used with deployment triggers')
      end
    end

    context 'with a stored group policy on a trigger without a group hierarchy' do
      let(:stored_policy) { create(:govern_policy, namespace: group, trigger_type: :deployment_requested) }

      it 'leaves an edit that does not touch the trigger' do
        expect(repository.update(stored_policy.id, { name: 'Renamed policy' }).name).to eq('Renamed policy')
      end

      it 'raises ValidationError when the trigger changes to another one without a group hierarchy' do
        expect { repository.update(stored_policy.id, { trigger_type: 'deployment_promoted' }) }
          .to raise_error(Gitlab::PolicyStore::ValidationError,
            "trigger_type deployment_promoted cannot be used by a namespace's policy")
      end

      it 'accepts moving it onto a trigger with a group hierarchy' do
        expect(repository.update(stored_policy.id, { trigger_type: 'project.after_create' }).trigger_type)
          .to eq('project.after_create')
      end
    end

    context 'with a stored tool call rule' do
      let(:file_rule) do
        { 'type' => 'ai_tool_call_control',
          'value' => { 'target' => 'file', 'operations' => ['read'], 'path_patterns' => ['(^|/)\\.env$'] } }
      end

      let(:stored_policy) do
        repository.create(organization_id: organization_id, namespace_id: group.id, name: 'Tool call rule policy',
          trigger_type: 'ai_agent.before_tool_call', mode: 'enforce', rules: [file_rule])
      end

      it 'raises ValidationError when the trigger moves off the tool call trigger' do
        expect { repository.update(stored_policy.id, { trigger_type: 'project.after_create' }) }
          .to raise_error(Gitlab::PolicyStore::ValidationError,
            'rule type ai_tool_call_control requires trigger_type ai_agent.before_tool_call')
      end

      it 'raises ValidationError when the rules gain one the tool call trigger cannot evaluate' do
        calendar_rule = { 'type' => 'calendar', 'value' => { 'days' => ['monday'] } }

        expect { repository.update(stored_policy.id, { rules: [file_rule, calendar_rule] }) }
          .to raise_error(Gitlab::PolicyStore::ValidationError,
            'rule type calendar cannot be used with trigger_type ai_agent.before_tool_call')
      end

      it 'raises ValidationError when a policy with such a rule moves onto the tool call trigger' do
        setting_policy = repository.create(organization_id: organization_id, namespace_id: group.id,
          name: 'Setting policy', trigger_type: 'project.before_settings_update', mode: 'enforce',
          rules: [{ 'type' => 'setting_validation', 'value' => { 'setting' => 'visibility', 'value' => 'private' } }])

        expect { repository.update(setting_policy.id, { trigger_type: 'ai_agent.before_tool_call' }) }
          .to raise_error(Gitlab::PolicyStore::ValidationError,
            'rule type setting_validation cannot be used with trigger_type ai_agent.before_tool_call')
      end
    end

    context 'with a stored tool call policy' do
      let(:stored_policy) do
        repository.create(organization_id: organization_id, namespace_id: group.id, name: 'Tool call policy',
          trigger_type: 'ai_agent.before_tool_call', mode: 'enforce', actions: [{ 'type' => 'ask_user' }])
      end

      it 'raises ValidationError when its mode changes from enforce' do
        expect { repository.update(stored_policy.id, { mode: 'warn' }) }
          .to raise_error(Gitlab::PolicyStore::ValidationError,
            'trigger_type ai_agent.before_tool_call requires mode enforce')
      end

      it 'raises ValidationError when a warn policy moves onto the tool call trigger' do
        warn_policy = repository.create(organization_id: organization_id, namespace_id: group.id,
          name: 'Warn policy', trigger_type: 'project.before_settings_update', actions: [{ 'type' => 'block' }])

        expect { repository.update(warn_policy.id, { trigger_type: 'ai_agent.before_tool_call' }) }
          .to raise_error(Gitlab::PolicyStore::ValidationError,
            'trigger_type ai_agent.before_tool_call requires mode enforce')
      end

      it 'raises ValidationError when the trigger moves off the tool call trigger' do
        expect { repository.update(stored_policy.id, { trigger_type: 'project.after_create' }) }
          .to raise_error(Gitlab::PolicyStore::ValidationError,
            'action type ask_user requires trigger_type ai_agent.before_tool_call')
      end

      it 'raises ValidationError when only its actions change to one the tool call trigger refuses' do
        expect { repository.update(stored_policy.id, { actions: [{ 'type' => 'require_approval' }] }) }
          .to raise_error(Gitlab::PolicyStore::ValidationError,
            'action type require_approval cannot be used with trigger_type ai_agent.before_tool_call')
      end

      it 'accepts changing only its actions to block' do
        expect(repository.update(stored_policy.id, { actions: [{ 'type' => 'block' }] }).actions)
          .to eq([{ 'type' => 'block' }])
      end

      it 'raises ValidationError when an ask_user action is added off the tool call trigger' do
        settings_policy = repository.create(organization_id: organization_id, namespace_id: group.id,
          name: 'Settings policy', trigger_type: 'project.before_settings_update')

        expect { repository.update(settings_policy.id, { actions: [{ 'type' => 'ask_user' }] }) }
          .to raise_error(Gitlab::PolicyStore::ValidationError,
            'action type ask_user requires trigger_type ai_agent.before_tool_call')
      end
    end

    it 'raises NotFound when the policy is deleted between the read and the lock' do
      id = policy.id
      allow_next_found_instance_of(Govern::Policy) do |record|
        allow(record).to receive(:with_lock).and_raise(ActiveRecord::RecordNotFound)
      end

      expect { repository.update(id, { name: 'Renamed' }) }
        .to raise_error(Gitlab::PolicyStore::NotFound, "Policy with id #{id} was not found")
    end

    # Create compiles from the caller's Hash and the rename recompiles from jsonb, so only
    # the round trip proves the two agree on more than the name.
    it 'recompiles a scope authored with symbol values without changing what it matches' do
      created = repository.create(organization_id: organization_id, name: 'Original name',
        trigger_type: 'deployment_requested',
        policy_scope: { match_mode: :any, groups: { including: [{ id: 10 }] } })

      updated = repository.update(created.id, name: 'Renamed policy')

      expect(updated.scope_rego).to include('Renamed policy')
      expect(updated.scope_rego.gsub('Renamed policy', 'Original name')).to eq(created.scope_rego)
    end

    it 'recomputes scope_dimensions when an update recompiles the scope' do
      created = repository.create(organization_id: organization_id, name: 'Originally scoped',
        trigger_type: 'deployment_requested', policy_scope: { compliance_frameworks: [{ id: 5 }] })

      updated = repository.update(created.id, policy_scope: { groups: { including: [{ id: 3 }] } })

      expect(updated.scope_dimensions).to eq(['groups'])
    end

    it 'generates a program on rename for a policy stored without one' do
      record = create(:govern_policy, namespace: group, scope_rego: nil, name: 'Original name')

      updated = repository.update(record.id, name: 'Renamed policy')

      expect(updated.scope_rego).to include('Renamed policy')
    end

    it 'leaves the row and its version untouched when a replacement rule does not parse', :aggregate_failures do
      expect { repository.update(policy.id, rules: [broken_rule]) }
        .to raise_error(Gitlab::PolicyStore::ValidationError, /\Arules\[0\] is invalid/)

      expect(Govern::Policy.find(policy.id)).to have_attributes(version: policy.version, rules: policy.rules)
    end
  end
end
# rubocop:enable Rails/SaveBang
