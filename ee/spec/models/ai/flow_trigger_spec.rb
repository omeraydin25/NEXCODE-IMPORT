# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowTrigger, feature_category: :dap_triggers do
  let_it_be(:project) { create(:project, :in_group) }
  let_it_be(:custom_item) { create(:ai_catalog_flow) }
  let_it_be(:external_agent_item) { create(:ai_catalog_third_party_flow) }
  let_it_be(:maintained_external_agent_item) do
    create(:ai_catalog_third_party_flow, :public, verification_level: :gitlab_maintained)
  end

  let_it_be(:foundational_item) { create(:ai_catalog_flow, :public, foundational_flow_reference: 'code_review/v1') }
  let_it_be(:user) { create(:service_account) }

  subject(:flow_trigger) { build(:ai_flow_trigger, project: project) }

  include_context 'with scheduled triggers available'

  def build_consumer_trigger(item, *traits)
    build(:ai_flow_trigger, :for_catalog_consumer, *traits, project: project,
      ai_catalog_item_consumer: create(:ai_catalog_item_consumer, :child_item_consumer,
        project: project, item: item))
  end

  describe 'associations' do
    it { is_expected.to belong_to(:project).optional }
    it { is_expected.to belong_to(:group).optional }
    it { is_expected.to belong_to(:user) }
    it { is_expected.to belong_to(:ai_catalog_item_consumer).class_name('Ai::Catalog::ItemConsumer').optional }

    it 'belongs to the factory consumer that manages it' do
      is_expected.to belong_to(:factory_consumer).class_name('Ai::Catalog::ItemConsumer')
        .inverse_of(:factory_managed_triggers).optional
    end
  end

  describe 'AUTONOMOUS_EVENT_TYPE_IDS' do
    it 'contains the scheduled and security_policy event types' do
      expect(described_class::AUTONOMOUS_EVENT_TYPE_IDS)
        .to contain_exactly(described_class::EVENT_TYPES[:scheduled], described_class::EVENT_TYPES[:security_policy])
    end
  end

  describe 'SYSTEM_EVENT_TYPE_IDS' do
    it 'contains only the security_policy event type' do
      expect(described_class::SYSTEM_EVENT_TYPE_IDS).to contain_exactly(described_class::EVENT_TYPES[:security_policy])
    end
  end

  describe 'WEBHOOK_EVENT_TYPES' do
    it 'lists the webhook scopes that are event types, without pipeline_hooks', :aggregate_failures do
      expect(described_class::WEBHOOK_EVENT_TYPES)
        .to contain_exactly(:merge_request_hooks, :issue_hooks, :note_hooks, :wiki_page_hooks)
      expect(described_class::EVENT_TYPES).to include(*described_class::WEBHOOK_EVENT_TYPES)
      expect(described_class::WEBHOOK_EVENT_TYPE_IDS)
        .to match_array(described_class::EVENT_TYPES.values_at(*described_class::WEBHOOK_EVENT_TYPES))
    end
  end

  describe 'factory_stage' do
    it 'maps each stage of the factory to its stored value' do
      is_expected.to define_enum_for(:factory_stage)
        .with_values(triage: 0, plan: 1, build: 2, verify: 3, review: 4, ship: 5)
        .with_prefix(:factory)
    end

    it 'has the same stages as Configuration::STAGES' do
      expect(described_class.factory_stages.keys)
        .to match_array(::Gitlab::Ai::DapFactory::Configuration::STAGES)
    end

    it 'is rejected on a group trigger, which a factory never manages' do
      group_trigger = build(:ai_flow_trigger, :for_inheritance_consumer, factory_stage: :build)

      expect(group_trigger).not_to be_valid
      expect(group_trigger.errors[:factory_stage]).to include('must be blank')
    end
  end

  describe 'factory_consumer' do
    let_it_be(:factory) { create(:ai_catalog_item_consumer, :for_software_factory, project: project) }

    def build_managed_trigger(**attributes)
      build(:ai_flow_trigger, project: project, factory_consumer: factory, factory_key: 'build',
        factory_definition_version: 1, **attributes)
    end

    it 'is valid with a key and a definition version' do
      expect(build_managed_trigger).to be_valid
    end

    it 'needs a key and a definition version', :aggregate_failures do
      trigger = build_managed_trigger(factory_key: nil, factory_definition_version: nil)

      expect(trigger).not_to be_valid
      expect(trigger.errors.attribute_names).to include(:factory_key, :factory_definition_version)
    end

    it 'limits the key to 64 characters', :aggregate_failures do
      trigger = build_managed_trigger(factory_key: 'a' * 65)

      expect(trigger).not_to be_valid
      expect(trigger.errors[:factory_key]).to include('is too long (maximum is 64 characters)')
    end

    it 'must be a factory enabled in the same project', :aggregate_failures do
      other_project_trigger = build_managed_trigger(project: create(:project))

      expect(other_project_trigger).not_to be_valid
      expect(other_project_trigger.errors[:factory_consumer])
        .to include('must be a Software Factory enabled in the project')
    end

    it 'must be a Software Factory', :aggregate_failures do
      flow = create(:ai_catalog_item_consumer, :for_flow, project: project)
      trigger = build_managed_trigger(factory_consumer: flow)

      expect(trigger).not_to be_valid
      expect(trigger.errors[:factory_consumer]).to include('must be a Software Factory enabled in the project')
    end

    it 'is rejected on a group trigger', :aggregate_failures do
      group_trigger = build(:ai_flow_trigger, :for_inheritance_consumer, factory_consumer: factory,
        factory_key: 'build', factory_definition_version: 1)

      expect(group_trigger).not_to be_valid
      expect(group_trigger.errors[:factory_consumer]).to include('must be blank')
    end

    context 'in the database' do
      let(:managed_trigger) { build_managed_trigger }

      before do
        managed_trigger.save!
      end

      it 'rejects a second trigger with the same key for the same factory' do
        expect { build_managed_trigger.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
      end

      it 'allows the same key for another factory' do
        other_project = create(:project)
        other_factory = create(:ai_catalog_item_consumer, :for_software_factory, project: other_project)

        expect do
          build_managed_trigger(project: other_project, factory_consumer: other_factory).save!
        end.to change { described_class.count }.by(1)
      end

      it 'rejects a factory consumer without a key and a definition version' do
        expect { managed_trigger.update_columns(factory_key: nil) }
          .to raise_error(ActiveRecord::StatementInvalid, /check_ai_flow_triggers_factory_fields_all_or_none/)
      end

      it 'rejects a key and a definition version without a factory consumer' do
        expect { managed_trigger.update_columns(factory_consumer_id: nil) }
          .to raise_error(ActiveRecord::StatementInvalid, /check_ai_flow_triggers_factory_fields_all_or_none/)
      end
    end

    it 'makes a key or a definition version without a factory invalid', :aggregate_failures do
      key_only = build(:ai_flow_trigger, project: project, factory_key: 'build')
      version_only = build(:ai_flow_trigger, project: project, factory_definition_version: 1)

      expect(key_only).not_to be_valid
      expect(key_only.errors[:factory_key]).to include('must be blank')
      expect(version_only).not_to be_valid
      expect(version_only.errors[:factory_definition_version]).to include('must be blank')
    end
  end

  describe 'RUN_STATUSES' do
    it 'maps every session status to a run status' do
      session_statuses = ::Ai::DuoWorkflows::Workflow.state_machines[:status].states.map(&:name)

      expect(described_class::RUN_STATUSES.keys).to match_array(session_statuses)
    end
  end

  describe 'SCHEDULE_RUN_STATUSES' do
    it 'maps every schedule last run status except success' do
      schedule_statuses = ::Ai::FlowSchedule.last_run_statuses.keys.map(&:to_sym) - [:success]

      expect(described_class::SCHEDULE_RUN_STATUSES.keys).to match_array(schedule_statuses)
    end
  end

  describe 'validations' do
    it { is_expected.to validate_presence_of(:event_types) }
    it { is_expected.to validate_presence_of(:description) }

    it { is_expected.to validate_length_of(:description).is_at_most(255) }
    it { is_expected.to validate_length_of(:config_path).is_at_most(255) }

    it { is_expected.to allow_value(true, false).for(:active) }
    it { is_expected.not_to allow_value(nil).for(:active) }

    describe 'exactly one of project or group' do
      it 'is invalid when both project and group are set' do
        flow_trigger = build(:ai_flow_trigger, project: project, group: create(:group))

        expect(flow_trigger).not_to be_valid
      end

      it 'is invalid when neither project nor group is set' do
        flow_trigger = build(:ai_flow_trigger, project: nil, group: nil)

        expect(flow_trigger).not_to be_valid
      end

      it 'is valid for a group-scoped trigger' do
        flow_trigger = build(:ai_flow_trigger, :for_inheritance_consumer)

        expect(flow_trigger).to be_valid
      end
    end

    describe 'group_trigger_belongs_to_inheritance_consumer' do
      it 'is valid when the group matches an inheritance consumer for the same group' do
        flow_trigger = build(:ai_flow_trigger, :for_inheritance_consumer)

        expect(flow_trigger).to be_valid
      end

      it 'is invalid when the consumer is not an inheritance consumer' do
        group = create(:group)
        consumer = create(:ai_catalog_item_consumer, :parent_item_consumer, group: group)
        flow_trigger = build(:ai_flow_trigger, project: nil, group: group, config_path: nil, user: nil,
          ai_catalog_item_consumer: consumer)

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:base])
          .to include('A group trigger must belong to an inheritance consumer of the same group')
      end

      it 'is invalid when the consumer belongs to a different group' do
        group = create(:group)
        other_group = create(:group)
        consumer = create(:ai_catalog_item_consumer, :inheritance, group: other_group)
        flow_trigger = build(:ai_flow_trigger, project: nil, group: group, config_path: nil, user: nil,
          ai_catalog_item_consumer: consumer)

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:base])
          .to include('A group trigger must belong to an inheritance consumer of the same group')
      end
    end

    describe 'group_trigger_not_autonomous' do
      it 'is invalid for a group trigger with an autonomous event type' do
        flow_trigger = build(:ai_flow_trigger, :for_inheritance_consumer, group: create(:group),
          event_types: [described_class::EVENT_TYPES[:scheduled]])

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:base])
          .to include('Scheduled automations are not supported for group configurations')
      end

      it 'is invalid for a group trigger mixing autonomous and other event types' do
        flow_trigger = build(:ai_flow_trigger, :for_inheritance_consumer, group: create(:group),
          event_types: [described_class::EVENT_TYPES[:scheduled], described_class::EVENT_TYPES[:mention]])

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:base])
          .to include('Scheduled automations are not supported for group configurations')
      end
    end

    describe 'group_trigger_consumer_unchanged' do
      let_it_be_with_reload(:group_trigger) { create(:ai_flow_trigger, :for_inheritance_consumer) }

      it 'is invalid when a persisted group trigger switches to another consumer' do
        group_trigger.ai_catalog_item_consumer =
          create(:ai_catalog_item_consumer, :inheritance, group: group_trigger.group)

        expect(group_trigger).not_to be_valid
        expect(group_trigger.errors[:base]).to include(s_('AICatalog|The flow of a group trigger cannot be changed'))
      end

      it 'is valid when other attributes change' do
        group_trigger.description = 'Updated description'

        expect(group_trigger).to be_valid
      end
    end

    describe 'group_trigger_consumer_has_no_trigger' do
      let_it_be_with_reload(:group_trigger) { create(:ai_flow_trigger, :for_inheritance_consumer) }

      it 'is invalid when the inheritance consumer already has a trigger' do
        new_trigger = build(:ai_flow_trigger, :for_inheritance_consumer, group: group_trigger.group,
          ai_catalog_item_consumer: group_trigger.ai_catalog_item_consumer)

        expect(new_trigger).not_to be_valid
        expect(new_trigger.errors[:base]).to include(s_('AICatalog|This group configuration already has a trigger'))
      end

      it 'does not report the trigger of a consumer in another group' do
        new_trigger = build(:ai_flow_trigger, :for_inheritance_consumer, group: create(:group),
          ai_catalog_item_consumer: group_trigger.ai_catalog_item_consumer)

        expect(new_trigger).not_to be_valid
        expect(new_trigger.errors[:base]).to contain_exactly(
          'A group trigger must belong to an inheritance consumer of the same group',
          s_('AICatalog|The flow and the automation must belong to the same project or group')
        )
      end

      it 'is valid when the persisted trigger is checked again' do
        expect(group_trigger).to be_valid
      end
    end

    describe 'filter' do
      it 'validates json_schema when filter changes' do
        flow_trigger.filter = { 'pipeline_hooks' => { 'unexpected' => true } }

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to be_present
      end

      it 'validates size limit when filter changes' do
        flow_trigger.filter = {
          'pipeline_hooks' => { 'rules' => [{ 'field' => 'a', 'operator' => 'eq', 'value' => 'b' * 9000 }] }
        }

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to be_present
      end
    end

    describe 'event_types_are_valid' do
      it 'rejects empty event_types array' do
        flow_trigger = build(:ai_flow_trigger, project: project, event_types: [])

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:event_types]).to include("can't be blank")
      end

      it 'rejects nil event_types' do
        flow_trigger = build(:ai_flow_trigger, project: project, event_types: nil)

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:event_types]).to include("can't be blank")
      end

      it 'allows valid event_types array' do
        flow_trigger = build(:ai_flow_trigger, project: project, event_types: [0])

        expect(flow_trigger).to be_valid
      end

      it 'allows the scheduled event type' do
        flow_trigger = build(:ai_flow_trigger, :autonomous, project: project)

        expect(flow_trigger).to be_valid
      end
    end

    describe 'webhook_event_types_available' do
      let(:merge_request_hooks) { described_class::EVENT_TYPES[:merge_request_hooks] }
      let(:mention) { described_class::EVENT_TYPES[:mention] }

      it 'allows every webhook event type with a filter on any payload field' do
        described_class::WEBHOOK_EVENT_TYPES.each do |event_type|
          trigger = build(:ai_flow_trigger, project: project, event_types: [described_class::EVENT_TYPES[event_type]],
            filter: { event_type.to_s => {
              'rules' => [{ 'field' => 'object_attributes.action', 'operator' => 'eq', 'value' => 'open' }]
            } })

          expect(trigger).to be_valid, "expected #{event_type} to be valid: #{trigger.errors.full_messages}"
        end
      end

      it 'allows saving a trigger that stored a webhook event type before the flag went off' do
        trigger = create(:ai_flow_trigger, project: project, event_types: [merge_request_hooks])
        stub_feature_flags(ai_flow_trigger_webhook_events: false)

        expect(trigger.update(active: false, event_types: [mention, merge_request_hooks])).to be(true)
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(ai_flow_trigger_webhook_events: false)
        end

        it 'rejects a new trigger with a webhook event type', :aggregate_failures do
          trigger = build(:ai_flow_trigger, project: project, event_types: [mention, merge_request_hooks])

          expect(trigger).to be_invalid
          expect(trigger.errors[:event_types])
            .to include(s_('AICatalog|cannot include webhook events because they are not available'))
        end

        it 'allows other event types' do
          expect(build(:ai_flow_trigger, project: project, event_types: [mention])).to be_valid
        end

        it 'rejects adding a webhook event type to a stored trigger', :aggregate_failures do
          trigger = create(:ai_flow_trigger, project: project, event_types: [mention])

          trigger.event_types = [mention, merge_request_hooks]

          expect(trigger).to be_invalid
          expect(trigger.errors[:event_types])
            .to include(s_('AICatalog|cannot include webhook events because they are not available'))
        end
      end

      context 'when the feature flag is enabled for the trigger project only' do
        before do
          stub_feature_flags(ai_flow_trigger_webhook_events: project)
        end

        it 'allows a webhook event type' do
          expect(build(:ai_flow_trigger, project: project, event_types: [merge_request_hooks])).to be_valid
        end
      end

      context 'when the feature flag is enabled for another project only' do
        before do
          stub_feature_flags(ai_flow_trigger_webhook_events: create(:project))
        end

        it 'rejects a webhook event type' do
          expect(build(:ai_flow_trigger, project: project, event_types: [merge_request_hooks])).to be_invalid
        end
      end
    end

    describe 'scheduled_event_type_available' do
      let(:flow_trigger) do
        build(:ai_flow_trigger, :autonomous, project: project)
      end

      it 'is valid when the feature flag is enabled' do
        expect(flow_trigger).to be_valid
      end

      it 'persists the trigger when scheduled triggers are enabled for the project', :aggregate_failures do
        expect(project.duo_scheduled_triggers_enabled).to be(true)

        expect { flow_trigger.save! }.to change { described_class.count }.by(1)
        expect(flow_trigger.event_types).to include(described_class::EVENT_TYPES[:scheduled])
      end

      it 'is invalid when the feature flag is disabled' do
        stub_feature_flags(autonomous_service_account_execution: false)

        expect(flow_trigger).to be_invalid
        expect(flow_trigger.errors[:event_types])
          .to include(s_('AICatalog|cannot include a schedule because scheduled automations are not available'))
      end

      it 'ignores the feature flag for other event types' do
        stub_feature_flags(autonomous_service_account_execution: false)
        flow_trigger.event_types = [described_class::EVENT_TYPES[:mention]]

        flow_trigger.autonomous_service_account = nil

        expect(flow_trigger).to be_valid
      end

      context 'when the trigger already has scheduled persisted' do
        let!(:persisted_flow_trigger) do
          create(:ai_flow_trigger, :autonomous, project: project)
        end

        it 'allows saving unrelated changes after the flag is disabled' do
          stub_feature_flags(autonomous_service_account_execution: false)

          expect(persisted_flow_trigger.update(active: false)).to be true
        end

        it 'still rejects adding scheduled to a trigger that did not have it before', :aggregate_failures do
          other_trigger = create(:ai_flow_trigger, :for_catalog_consumer, project: project,
            event_types: [described_class::EVENT_TYPES[:mention]])
          stub_feature_flags(autonomous_service_account_execution: false)

          other_trigger.event_types = [described_class::EVENT_TYPES[:scheduled]]
          other_trigger.autonomous_service_account = create(:service_account, composite_identity_enforced: false)

          expect(other_trigger).to be_invalid
          expect(other_trigger.errors[:event_types])
            .to include(s_('AICatalog|cannot include a schedule because scheduled automations are not available'))
        end
      end

      it 'treats a trigger with no container as turned off', :aggregate_failures do
        trigger = build(:ai_flow_trigger, :autonomous)
        trigger.project = nil

        expect(trigger).to be_invalid
        expect(trigger.errors[:event_types])
          .to include(s_('AICatalog|cannot include a schedule because scheduled automations are turned off'))
      end

      context 'when scheduled triggers are turned off' do
        let_it_be_with_reload(:project) { create(:project, :in_group) }

        before do
          project.project_setting.update!(duo_scheduled_triggers_enabled: false)
        end

        it 'is invalid', :aggregate_failures do
          expect(flow_trigger).to be_invalid
          expect(flow_trigger.errors[:event_types])
            .to include(s_('AICatalog|cannot include a schedule because scheduled automations are turned off'))
        end

        it 'ignores the setting for other event types' do
          flow_trigger.event_types = [described_class::EVENT_TYPES[:mention]]
          flow_trigger.autonomous_service_account = nil

          expect(flow_trigger).to be_valid
        end

        it 'allows saving unrelated changes on a trigger that already has scheduled' do
          setting = project.project_setting
          setting.update!(duo_scheduled_triggers_enabled: true)
          persisted = create(:ai_flow_trigger, :autonomous, project: project)
          setting.update!(duo_scheduled_triggers_enabled: false)

          expect(persisted.update(active: false)).to be true
        end

        context 'when the feature flag is disabled' do
          before do
            stub_feature_flags(autonomous_service_account_execution: false)
          end

          it 'reports both reasons', :aggregate_failures do
            expect(flow_trigger).to be_invalid
            expect(flow_trigger.errors[:event_types]).to contain_exactly(
              s_('AICatalog|cannot include a schedule because scheduled automations are not available'),
              s_('AICatalog|cannot include a schedule because scheduled automations are turned off')
            )
          end
        end
      end
    end

    describe 'scheduled_event_type_beta_available' do
      let(:flow_trigger) { build(:ai_flow_trigger, :autonomous, project: project) }

      context 'when experiment and beta features are turned off' do
        before do
          stub_application_setting(instance_level_ai_beta_features_enabled: false)
        end

        it 'is invalid', :aggregate_failures do
          expect(flow_trigger).to be_invalid
          expect(flow_trigger.errors[:event_types])
            .to include(
              s_('AICatalog|cannot include a schedule unless experiment and beta features are turned on')
            )
        end

        it 'ignores the gate for other event types' do
          flow_trigger.event_types = [described_class::EVENT_TYPES[:mention]]
          flow_trigger.autonomous_service_account = nil

          expect(flow_trigger).to be_valid
        end

        it 'allows saving unrelated changes on a trigger that already has scheduled' do
          stub_application_setting(instance_level_ai_beta_features_enabled: true)
          persisted = create(:ai_flow_trigger, :autonomous, project: project)
          stub_application_setting(instance_level_ai_beta_features_enabled: false)

          expect(persisted.update(active: false)).to be true
        end

        it 'still rejects adding scheduled to a trigger that did not have it before', :aggregate_failures do
          other_trigger = create(:ai_flow_trigger, :for_catalog_consumer, project: project,
            event_types: [described_class::EVENT_TYPES[:mention]])

          other_trigger.event_types = [described_class::EVENT_TYPES[:scheduled]]
          other_trigger.autonomous_service_account = create(:service_account, composite_identity_enforced: false)

          expect(other_trigger).to be_invalid
          expect(other_trigger.errors[:event_types])
            .to include(
              s_('AICatalog|cannot include a schedule unless experiment and beta features are turned on')
            )
        end
      end

      context 'on SaaS' do
        let_it_be_with_reload(:saas_project) { create(:project, :in_group) }

        let(:flow_trigger) { build(:ai_flow_trigger, :autonomous, project: saas_project) }

        before do
          stub_saas_features(gitlab_com_subscriptions: true)
          stub_application_setting(instance_level_ai_beta_features_enabled: false)
        end

        it 'reads the root namespace setting rather than the instance setting' do
          saas_project.root_ancestor.namespace_settings.update!(experiment_features_enabled: true)

          expect(flow_trigger).to be_valid
        end

        it 'is invalid when the root namespace has experiment features turned off', :aggregate_failures do
          saas_project.root_ancestor.namespace_settings.update!(experiment_features_enabled: false)

          expect(flow_trigger).to be_invalid
          expect(flow_trigger.errors[:event_types])
            .to include(
              s_('AICatalog|cannot include a schedule unless experiment and beta features are turned on')
            )
        end
      end
    end

    describe 'filter_keys_match_event_types' do
      it 'allows filter keys that match event_types' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: { 'pipeline_hooks' => { 'rules' => [] } })

        expect(flow_trigger).to be_valid
      end

      it 'rejects filter keys that are not present in event_types' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:mention]],
          filter: { 'pipeline_hooks' => { 'rules' => [] } })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(s_('AICatalog|contains filters for event types that are not selected: %{event_types}'),
            event_types: 'pipeline_hooks')
        )
      end

      it 'allows a blank filter regardless of event_types' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:mention]],
          filter: {})

        expect(flow_trigger).to be_valid
      end

      where(:non_hash_filter) { [123, 'a string', [1, 2, 3], true] }

      with_them do
        it 'falls through to the JSON schema validator without raising' do
          flow_trigger = build(:ai_flow_trigger,
            project: project,
            event_types: [::Ai::FlowTrigger::EVENT_TYPES[:mention]],
            filter: non_hash_filter)

          expect { flow_trigger.valid? }.not_to raise_error
          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:filter]).to include('must be a valid json schema')
        end
      end
    end

    describe 'scheduled filter schema' do
      def scheduled_trigger(config)
        build(:ai_flow_trigger,
          :autonomous,
          project: project,
          filter: { 'scheduled' => config })
      end

      it 'allows a full schedule config' do
        trigger = scheduled_trigger(
          'frequency' => 'WEEKLY', 'minute' => 30, 'hour' => 14, 'dayOfWeek' => 3, 'timezone' => 'America/New_York'
        )

        expect(trigger).to be_valid
      end

      it 'allows a config with only a frequency' do
        expect(scheduled_trigger('frequency' => 'HOURLY')).to be_valid
      end

      where(:invalid_config) do
        [
          [{ 'frequency' => 'SOMETIMES' }],
          [{ 'minute' => 30 }],
          [{ 'frequency' => 'DAILY', 'minute' => 60 }],
          [{ 'frequency' => 'DAILY', 'hour' => 24 }],
          [{ 'frequency' => 'WEEKLY', 'dayOfWeek' => 7 }],
          [{ 'frequency' => 'MONTHLY', 'dayOfMonth' => 29 }],
          [{ 'frequency' => 'DAILY', 'unknown' => 'key' }]
        ]
      end

      with_them do
        it 'rejects the config' do
          trigger = scheduled_trigger(invalid_config)

          expect(trigger).not_to be_valid
          expect(trigger.errors[:filter]).to include('must be a valid json schema')
        end
      end
    end

    describe 'filter_action_values_allowed' do
      it 'allows valid merge_request action values' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:merge_request]],
          filter: {
            'merge_request' => {
              'match' => 'any',
              'rules' => [
                { 'field' => 'action', 'operator' => 'eq', 'value' => 'approved' },
                { 'field' => 'action', 'operator' => 'eq', 'value' => 'merged' }
              ]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'allows the created merge_request action value' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:merge_request]],
          filter: {
            'merge_request' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'action', 'operator' => 'eq', 'value' => 'created' }]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'allows the requested_changes merge_request action value' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:merge_request]],
          filter: {
            'merge_request' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'action', 'operator' => 'eq', 'value' => 'requested_changes' }]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'allows valid work_item action values' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:work_item]],
          filter: {
            'work_item' => {
              'match' => 'any',
              'rules' => [
                { 'field' => 'action', 'operator' => 'eq', 'value' => 'created' },
                { 'field' => 'action', 'operator' => 'eq', 'value' => 'status_changed' }
              ]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'rejects a typo in merge_request action value', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:merge_request]],
          filter: {
            'merge_request' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'action', 'operator' => 'eq', 'value' => 'approveed' }]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(
            s_('AICatalog|contains invalid action values for %{event_type}: %{values}. ' \
              'Allowed values are: %{allowed_values}'),
            event_type: 'merge_request', values: 'approveed',
            allowed_values: 'approved, created, merged, pipeline_failed, pushed, requested_changes')
        )
      end

      it 'rejects invalid work_item action values', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:work_item]],
          filter: {
            'work_item' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'action', 'operator' => 'eq', 'value' => 'updated' }]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(
            s_('AICatalog|contains invalid action values for %{event_type}: %{values}. ' \
              'Allowed values are: %{allowed_values}'),
            event_type: 'work_item', values: 'updated',
            allowed_values: 'created, status_changed')
        )
      end

      it 'validates action values inside nested groups', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:merge_request]],
          filter: {
            'merge_request' => {
              'match' => 'all',
              'rules' => [
                {
                  'type' => 'group',
                  'match' => 'any',
                  'rules' => [{ 'field' => 'action', 'operator' => 'eq', 'value' => 'invalid_action' }]
                }
              ]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(
            s_('AICatalog|contains invalid action values for %{event_type}: %{values}. ' \
              'Allowed values are: %{allowed_values}'),
            event_type: 'merge_request', values: 'invalid_action',
            allowed_values: 'approved, created, merged, pipeline_failed, pushed, requested_changes')
        )
      end

      it 'validates action values in array form for in operator', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:work_item]],
          filter: {
            'work_item' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'action', 'operator' => 'in', 'value' => %w[created invalid_action] }]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(
            s_('AICatalog|contains invalid action values for %{event_type}: %{values}. ' \
              'Allowed values are: %{allowed_values}'),
            event_type: 'work_item', values: 'invalid_action',
            allowed_values: 'created, status_changed')
        )
      end

      it 'does not add action value errors for event types without an action allowlist' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [
                { 'field' => 'object_attributes.status', 'operator' => 'eq', 'value' => 'failed' }
              ]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'rejects nil action values', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:merge_request]],
          filter: {
            'merge_request' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'action', 'operator' => 'eq', 'value' => nil }]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(s_('AICatalog|action values for %{event_type} cannot be blank'), event_type: 'merge_request')
        )
      end

      it 'stops collecting action values beyond MAX_DEPTH', :aggregate_failures do
        deeply_nested = { 'field' => 'action', 'operator' => 'eq', 'value' => 'deep_action' }
        Gitlab::FilterEvaluator::MAX_DEPTH.times do
          deeply_nested = { 'type' => 'group', 'match' => 'all', 'rules' => [deeply_nested] }
        end

        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:merge_request]],
          filter: {
            'merge_request' => {
              'match' => 'all',
              'rules' => [deeply_nested]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'still validates action values at exactly MAX_DEPTH', :aggregate_failures do
        deeply_nested = { 'field' => 'action', 'operator' => 'eq', 'value' => 'invalid_deep_action' }
        (Gitlab::FilterEvaluator::MAX_DEPTH - 1).times do
          deeply_nested = { 'type' => 'group', 'match' => 'all', 'rules' => [deeply_nested] }
        end

        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:merge_request]],
          filter: {
            'merge_request' => {
              'match' => 'all',
              'rules' => [deeply_nested]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(
            s_('AICatalog|contains invalid action values for %{event_type}: %{values}. ' \
              'Allowed values are: %{allowed_values}'),
            event_type: 'merge_request', values: 'invalid_deep_action',
            allowed_values: 'approved, created, merged, pipeline_failed, pushed, requested_changes')
        )
      end

      it 'allows a blank filter' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:merge_request]],
          filter: {})

        expect(flow_trigger).to be_valid
      end
    end

    describe 'filter_pipeline_failed_action_for_developer' do
      def build_trigger(rule)
        build(:ai_flow_trigger, project: project, event_types: [::Ai::FlowTrigger::EVENT_TYPES[:merge_request]],
          filter: { 'merge_request' => { 'rules' => [rule] } })
      end

      let(:selecting_rule) { { 'field' => 'action', 'operator' => 'in', 'value' => %w[pipeline_failed] } }

      it 'allows the pipeline_failed action for Duo Developer' do
        flow_trigger = build_trigger(selecting_rule)
        allow(flow_trigger).to receive(:developer_flow?).and_return(true)

        expect(flow_trigger).to be_valid
      end

      { 'eq' => 'pipeline_failed', 'in' => %w[pipeline_failed], 'contains' => 'pipeline_failed' }
        .each do |operator, value|
        it "rejects the pipeline_failed action with #{operator} for another flow", :aggregate_failures do
          flow_trigger = build_trigger({ 'field' => 'action', 'operator' => operator, 'value' => value })

          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:filter]).to include(
            s_('AICatalog|cannot use the Pipeline failed action of the Merge request event ' \
              'with this flow. Only Duo Developer supports this action.')
          )
        end
      end

      { 'ne' => 'pipeline_failed', 'not_in' => %w[pipeline_failed], 'not_contains' => 'pipeline_failed' }
        .each do |operator, value|
        it "allows another flow to exclude the pipeline_failed action with #{operator}" do
          flow_trigger = build_trigger({ 'field' => 'action', 'operator' => operator, 'value' => value })

          expect(flow_trigger).to be_valid
        end
      end
    end

    describe 'pushed action validations', :aggregate_failures do
      let(:pushed_filter) do
        { 'merge_request' => { 'rules' => [{ 'field' => 'action', 'operator' => 'in', 'value' => %w[pushed] }] } }
      end

      let(:flow_trigger) do
        build(:ai_flow_trigger, project: project, event_types: [::Ai::FlowTrigger::EVENT_TYPES[:merge_request]],
          filter: pushed_filter)
      end

      it 'allows the pushed action' do
        expect(flow_trigger).to be_valid
      end

      context 'when flow is Developer' do
        before do
          allow(flow_trigger).to receive(:developer_flow?).and_return(true)
        end

        it 'rejects the pushed action' do
          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:filter])
            .to include(format(
              s_('AICatalog|cannot use the %{action} action of the Merge request event with Duo Developer'),
              action: 'pushed'))
        end
      end

      context 'when the feature flag is enabled only for the top-level group of the project' do
        before do
          stub_feature_flags(ai_flow_trigger_merge_request_pushed: project.root_ancestor)
        end

        it 'allows the pushed action' do
          expect(flow_trigger).to be_valid
        end
      end

      context 'when the ai_flow_trigger_merge_request_pushed feature flag is disabled' do
        before do
          stub_feature_flags(ai_flow_trigger_merge_request_pushed: false)
        end

        it 'rejects a new pushed action', :aggregate_failures do
          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:filter])
            .to include(
              s_('AICatalog|cannot use the Pushed action of the Merge request event because it is not available')
            )
        end

        it 'allows other edits of a trigger that already selects the pushed action' do
          stub_feature_flags(ai_flow_trigger_merge_request_pushed: true)
          flow_trigger.save!
          stub_feature_flags(ai_flow_trigger_merge_request_pushed: false)

          flow_trigger.description = 'Changed description'

          expect(flow_trigger).to be_valid
        end
      end
    end

    describe '#selects_merge_request_action?' do
      def trigger_with(rule)
        build(:ai_flow_trigger, project: project, event_types: [::Ai::FlowTrigger::EVENT_TYPES[:merge_request]],
          filter: { 'merge_request' => { 'rules' => [rule] } })
      end

      it 'is true for a rule that selects the action' do
        flow_trigger = trigger_with({ 'field' => 'action', 'operator' => 'in', 'value' => %w[merged pushed] })

        expect(flow_trigger.selects_merge_request_action?('pushed')).to be(true)
      end

      it 'is false for a rule that excludes the action' do
        flow_trigger = trigger_with({ 'field' => 'action', 'operator' => 'not_in', 'value' => %w[pushed] })

        expect(flow_trigger.selects_merge_request_action?('pushed')).to be(false)
      end

      it 'is false for a filter without an action rule' do
        flow_trigger = build(:ai_flow_trigger, project: project, filter: {})

        expect(flow_trigger.selects_merge_request_action?('pushed')).to be(false)
      end
    end

    describe 'filter_fields_and_values_allowed' do
      it 'allows the filter shape the frontend writes' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'rules' => [
                {
                  'field' => 'object_attributes.status',
                  'operator' => 'in',
                  'value' => %w[running success failed canceled]
                }
              ]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'allows a single valid status value' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'object_attributes.status', 'operator' => 'eq', 'value' => 'failed' }]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'allows source rules with a valid pipeline source' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [
                { 'field' => 'object_attributes.status', 'operator' => 'eq', 'value' => 'failed' },
                { 'field' => 'object_attributes.source', 'operator' => 'eq', 'value' => 'merge_request_event' }
              ]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'allows merge_request title rules with any value' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'merge_request.title', 'operator' => 'not_contains', 'value' => 'Draft:' }]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'allows ref rules with any value' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'object_attributes.ref', 'operator' => 'eq', 'value' => 'main' }]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'allows default_branch rules with true values' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'object_attributes.default_branch', 'operator' => 'eq', 'value' => true }]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'allows default_branch rules with false values' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'object_attributes.default_branch', 'operator' => 'eq', 'value' => false }]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'rejects non-boolean default_branch values', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'object_attributes.default_branch', 'operator' => 'eq', 'value' => 'yes' }]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(
            s_('AICatalog|contains invalid %{field} values for %{event_type}: %{values}. ' \
              'Allowed values are: %{allowed_values}'),
            field: 'object_attributes.default_branch', event_type: 'pipeline_hooks', values: 'yes',
            allowed_values: 'true, false')
        )
      end

      it 'allows tag rules with true values' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'object_attributes.tag', 'operator' => 'eq', 'value' => true }]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'allows tag rules with false values' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'object_attributes.tag', 'operator' => 'eq', 'value' => false }]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'rejects non-boolean tag values', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'object_attributes.tag', 'operator' => 'eq', 'value' => 'v1.0.0' }]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(
            s_('AICatalog|contains invalid %{field} values for %{event_type}: %{values}. ' \
              'Allowed values are: %{allowed_values}'),
            field: 'object_attributes.tag', event_type: 'pipeline_hooks', values: 'v1.0.0',
            allowed_values: 'true, false')
        )
      end

      it 'rejects nil values even for fields without a value allowlist', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'merge_request.title', 'operator' => 'eq', 'value' => nil }]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(s_('AICatalog|%{field} values for %{event_type} cannot be blank'),
            field: 'merge_request.title', event_type: 'pipeline_hooks')
        )
      end

      it 'rejects invalid status values', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'object_attributes.status', 'operator' => 'eq', 'value' => 'passed' }]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(
            s_('AICatalog|contains invalid %{field} values for %{event_type}: %{values}. ' \
              'Allowed values are: %{allowed_values}'),
            field: 'object_attributes.status', event_type: 'pipeline_hooks', values: 'passed',
            allowed_values: 'running, success, failed, canceled')
        )
      end

      it 'rejects invalid source values', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [
                { 'field' => 'object_attributes.source', 'operator' => 'eq', 'value' => 'marge_request_event' }
              ]
            }
          })

        allowed_sources = described_class::ALLOWED_FILTER_FIELDS['pipeline_hooks']['object_attributes.source']

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(
            s_('AICatalog|contains invalid %{field} values for %{event_type}: %{values}. ' \
              'Allowed values are: %{allowed_values}'),
            field: 'object_attributes.source', event_type: 'pipeline_hooks', values: 'marge_request_event',
            allowed_values: allowed_sources.join(', '))
        )
      end

      it 'rejects unknown fields', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'object_attributes.not_a_real_field', 'operator' => 'eq', 'value' => 'main' }]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(
            s_('AICatalog|contains invalid fields for %{event_type}: %{fields}. Allowed fields are: %{allowed_fields}'),
            event_type: 'pipeline_hooks', fields: 'object_attributes.not_a_real_field',
            allowed_fields: 'object_attributes.status, object_attributes.source, ' \
              'object_attributes.ref, object_attributes.default_branch, object_attributes.tag, ' \
              'merge_request.title')
        )
      end

      it 'rejects an invalid field and an invalid value together', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [
                { 'field' => 'object_attributes.not_a_real_field', 'operator' => 'eq', 'value' => 'main' },
                { 'field' => 'object_attributes.status', 'operator' => 'eq', 'value' => 'passed' }
              ]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(
            s_('AICatalog|contains invalid fields for %{event_type}: %{fields}. Allowed fields are: %{allowed_fields}'),
            event_type: 'pipeline_hooks', fields: 'object_attributes.not_a_real_field',
            allowed_fields: 'object_attributes.status, object_attributes.source, ' \
              'object_attributes.ref, object_attributes.default_branch, object_attributes.tag, ' \
              'merge_request.title')
        )
        expect(flow_trigger.errors[:filter]).to include(
          format(
            s_('AICatalog|contains invalid %{field} values for %{event_type}: %{values}. ' \
              'Allowed values are: %{allowed_values}'),
            field: 'object_attributes.status', event_type: 'pipeline_hooks', values: 'passed',
            allowed_values: 'running, success, failed, canceled')
        )
      end

      it 'validates fields and values inside nested groups', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [
                {
                  'type' => 'group',
                  'match' => 'any',
                  'rules' => [{ 'field' => 'object_attributes.status', 'operator' => 'eq', 'value' => 'passed' }]
                }
              ]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(
            s_('AICatalog|contains invalid %{field} values for %{event_type}: %{values}. ' \
              'Allowed values are: %{allowed_values}'),
            field: 'object_attributes.status', event_type: 'pipeline_hooks', values: 'passed',
            allowed_values: 'running, success, failed, canceled')
        )
      end

      it 'rejects invalid status values in array form for in operator', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'object_attributes.status', 'operator' => 'in', 'value' => %w[failed passed] }]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(
            s_('AICatalog|contains invalid %{field} values for %{event_type}: %{values}. ' \
              'Allowed values are: %{allowed_values}'),
            field: 'object_attributes.status', event_type: 'pipeline_hooks', values: 'passed',
            allowed_values: 'running, success, failed, canceled')
        )
      end

      it 'rejects empty array values', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'object_attributes.status', 'operator' => 'in', 'value' => [] }]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(s_('AICatalog|%{field} values for %{event_type} cannot be blank'),
            field: 'object_attributes.status', event_type: 'pipeline_hooks')
        )
      end

      it 'rejects blank values inside arrays', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'object_attributes.status', 'operator' => 'in', 'value' => ['failed', ''] }]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(s_('AICatalog|%{field} values for %{event_type} cannot be blank'),
            field: 'object_attributes.status', event_type: 'pipeline_hooks')
        )
      end

      it 'rejects nil status values', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'object_attributes.status', 'operator' => 'eq', 'value' => nil }]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(s_('AICatalog|%{field} values for %{event_type} cannot be blank'),
            field: 'object_attributes.status', event_type: 'pipeline_hooks')
        )
      end

      it 'stops collecting rules beyond MAX_DEPTH' do
        deeply_nested = { 'field' => 'object_attributes.status', 'operator' => 'eq', 'value' => 'passed' }
        Gitlab::FilterEvaluator::MAX_DEPTH.times do
          deeply_nested = { 'type' => 'group', 'match' => 'all', 'rules' => [deeply_nested] }
        end

        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [deeply_nested]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'still validates rules at exactly MAX_DEPTH', :aggregate_failures do
        deeply_nested = { 'field' => 'object_attributes.status', 'operator' => 'eq', 'value' => 'passed' }
        (Gitlab::FilterEvaluator::MAX_DEPTH - 1).times do
          deeply_nested = { 'type' => 'group', 'match' => 'all', 'rules' => [deeply_nested] }
        end

        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            'pipeline_hooks' => {
              'match' => 'all',
              'rules' => [deeply_nested]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(
            s_('AICatalog|contains invalid %{field} values for %{event_type}: %{values}. ' \
              'Allowed values are: %{allowed_values}'),
            field: 'object_attributes.status', event_type: 'pipeline_hooks', values: 'passed',
            allowed_values: 'running, success, failed, canceled')
        )
      end

      it 'allows a blank filter' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {})

        expect(flow_trigger).to be_valid
      end

      it 'skips validation for event types without a field allowlist' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:mention]],
          filter: {
            'mention' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'anything', 'operator' => 'eq', 'value' => 'whatever' }]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'does not add field errors for merge_request action filters' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:merge_request]],
          filter: {
            'merge_request' => {
              'match' => 'all',
              'rules' => [{ 'field' => 'action', 'operator' => 'eq', 'value' => 'approved' }]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'allows a work_item filter with a status.name rule' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:work_item]],
          filter: {
            'work_item' => {
              'rules' => [
                { 'field' => 'action', 'operator' => 'in', 'value' => ['status_changed'] },
                { 'field' => 'status.name', 'operator' => 'in', 'value' => ['In progress', 'Done'] }
              ]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'allows a work_item filter with only an action rule and no status.name rule' do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:work_item]],
          filter: {
            'work_item' => {
              'rules' => [
                { 'field' => 'action', 'operator' => 'in', 'value' => ['status_changed'] }
              ]
            }
          })

        expect(flow_trigger).to be_valid
      end

      it 'rejects a work_item filter with an unknown field', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:work_item]],
          filter: {
            'work_item' => {
              'rules' => [
                { 'field' => 'action', 'operator' => 'in', 'value' => ['status_changed'] },
                { 'field' => 'status.category', 'operator' => 'eq', 'value' => 'started' }
              ]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(
            s_('AICatalog|contains invalid fields for %{event_type}: %{fields}. Allowed fields are: %{allowed_fields}'),
            event_type: 'work_item', fields: 'status.category',
            allowed_fields: 'action, status.name, work_item_type_id, software_factory_enabled')
        )
      end

      it 'reports a blank work_item action value once', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:work_item]],
          filter: {
            'work_item' => {
              'rules' => [{ 'field' => 'action', 'operator' => 'in', 'value' => [''] }]
            }
          })

        expect(flow_trigger).not_to be_valid
        blank_error = format(s_('AICatalog|action values for %{event_type} cannot be blank'), event_type: 'work_item')

        expect(flow_trigger.errors[:filter].count(blank_error)).to eq(1)
      end

      it 'rejects a blank status.name value for work_item', :aggregate_failures do
        flow_trigger = build(:ai_flow_trigger,
          project: project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:work_item]],
          filter: {
            'work_item' => {
              'rules' => [
                { 'field' => 'action', 'operator' => 'in', 'value' => ['status_changed'] },
                { 'field' => 'status.name', 'operator' => 'in', 'value' => ['In progress', ''] }
              ]
            }
          })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:filter]).to include(
          format(s_('AICatalog|%{field} values for %{event_type} cannot be blank'),
            field: 'status.name', event_type: 'work_item')
        )
      end

      context 'with a work_item_type_id rule' do
        let_it_be(:task_type_id) { ::WorkItems::TypesFramework::Provider.new(project).find_by_base_type(:task).id }

        def work_item_type_filter(value, operator: 'in')
          {
            'work_item' => {
              'rules' => [
                { 'field' => 'action', 'operator' => 'in', 'value' => ['status_changed'] },
                { 'field' => 'work_item_type_id', 'operator' => operator, 'value' => value }
              ]
            }
          }
        end

        def build_work_item_type_trigger(value, operator: 'in')
          build(:ai_flow_trigger,
            project: project,
            event_types: [::Ai::FlowTrigger::EVENT_TYPES[:work_item]],
            filter: work_item_type_filter(value, operator: operator))
        end

        def create_work_item_type_trigger(value)
          create(:ai_flow_trigger,
            project: project,
            event_types: [::Ai::FlowTrigger::EVENT_TYPES[:work_item]],
            filter: work_item_type_filter(value))
        end

        def invalid_type_ids_error(values)
          format(
            s_('AICatalog|contains invalid work item type IDs for the Work item event: %{values}. ' \
              'Values must be integer IDs of work item types of the project or group'),
            values: values)
        end

        it 'allows the ID of a system-defined type' do
          expect(build_work_item_type_trigger([task_type_id])).to be_valid
        end

        it 'allows the ID of a custom type of the namespace' do
          custom_type = create(:work_item_custom_type, :with_organization, organization: project.organization)

          expect(build_work_item_type_trigger([task_type_id, custom_type.id])).to be_valid
        end

        it 'allows an archived custom type, because its work items can still change status' do
          custom_type = create(:work_item_custom_type, :with_organization, :archived,
            organization: project.organization)

          expect(build_work_item_type_trigger([custom_type.id])).to be_valid
        end

        # Work items of a converted type keep the ID of the system-defined type, so events never carry
        # the custom type's own ID.
        it 'allows the system-defined ID of a converted type and rejects its own ID', :aggregate_failures do
          converted_type = create(:work_item_custom_type, :with_organization, :converted_from_task,
            organization: project.organization)

          flow_trigger = build_work_item_type_trigger([converted_type.persistable_id, converted_type.id])

          expect(converted_type.persistable_id).to eq(task_type_id)
          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:filter]).to include(invalid_type_ids_error(converted_type.id))
        end

        it 'checks the types of the group of a group-level trigger', :aggregate_failures do
          group = create(:group)
          custom_type = create(:work_item_custom_type, :with_organization, organization: group.organization)
          flow_trigger = build(:ai_flow_trigger, :for_inheritance_consumer,
            group: group,
            event_types: [::Ai::FlowTrigger::EVENT_TYPES[:work_item]],
            filter: work_item_type_filter([custom_type.id]))

          expect(flow_trigger).to be_valid

          flow_trigger.filter = work_item_type_filter([custom_type.id, non_existing_record_id])

          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:filter]).to include(invalid_type_ids_error(non_existing_record_id))
        end

        it 'does not check the IDs again when the filter does not change' do
          flow_trigger = create_work_item_type_trigger([task_type_id])
          flow_trigger.update_column(:filter, work_item_type_filter([non_existing_record_id]))

          flow_trigger.reload.active = false

          expect(flow_trigger).to be_valid
        end

        # A stored ID can stop resolving, for example after a project transfer to another root namespace.
        it 'allows a filter change that keeps a stored ID that no longer resolves' do
          flow_trigger = create_work_item_type_trigger([task_type_id])
          flow_trigger.update_column(:filter, work_item_type_filter([non_existing_record_id]))

          flow_trigger.reload.filter = work_item_type_filter([non_existing_record_id, task_type_id])

          expect(flow_trigger).to be_valid
        end

        it 'rejects an invalid ID that a filter change adds', :aggregate_failures do
          flow_trigger = create_work_item_type_trigger([task_type_id])

          flow_trigger.filter = work_item_type_filter([task_type_id, non_existing_record_id])

          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:filter]).to include(invalid_type_ids_error(non_existing_record_id))
        end

        it 'allows the in and not_in operators, with a list or a single ID', :aggregate_failures do
          expect(build_work_item_type_trigger(task_type_id)).to be_valid
          expect(build_work_item_type_trigger([task_type_id], operator: 'not_in')).to be_valid
        end

        it 'rejects the other operators', :aggregate_failures do
          %w[eq ne gt lt contains not_contains].each do |operator|
            flow_trigger = build_work_item_type_trigger([task_type_id], operator: operator)

            expect(flow_trigger).not_to be_valid
            expect(flow_trigger.errors[:filter]).to include(
              format(
                s_('AICatalog|contains invalid %{field} operators for %{event_type}: %{operators}. ' \
                  'Allowed operators are: %{allowed_operators}'),
                field: 'work_item_type_id', event_type: 'work_item', operators: operator,
                allowed_operators: 'in, not_in'))
          end
        end

        it 'rejects an ID that is not a type of the namespace', :aggregate_failures do
          flow_trigger = build_work_item_type_trigger([task_type_id, non_existing_record_id])

          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:filter]).to include(invalid_type_ids_error(non_existing_record_id))
        end

        it 'rejects an ID given as a string', :aggregate_failures do
          flow_trigger = build_work_item_type_trigger([task_type_id.to_s])

          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:filter]).to include(invalid_type_ids_error(%("#{task_type_id}")))
        end

        it 'rejects a blank value', :aggregate_failures do
          flow_trigger = build_work_item_type_trigger([nil])

          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:filter]).to include(
            format(s_('AICatalog|%{field} values for %{event_type} cannot be blank'),
              field: 'work_item_type_id', event_type: 'work_item')
          )
        end
      end

      context 'with a software_factory_enabled rule' do
        def software_factory_filter(value, operator: 'in')
          {
            'work_item' => {
              'rules' => [
                { 'field' => 'action', 'operator' => 'in', 'value' => ['status_changed'] },
                { 'field' => 'software_factory_enabled', 'operator' => operator, 'value' => value }
              ]
            }
          }
        end

        def build_software_factory_trigger(value, operator: 'in')
          build(:ai_flow_trigger,
            project: project,
            event_types: [::Ai::FlowTrigger::EVENT_TYPES[:work_item]],
            filter: software_factory_filter(value, operator: operator))
        end

        it 'allows the in operator with true or false', :aggregate_failures do
          expect(build_software_factory_trigger([true])).to be_valid
          expect(build_software_factory_trigger([false])).to be_valid
        end

        it 'rejects the other operators', :aggregate_failures do
          %w[eq ne gt lt contains not_contains not_in].each do |operator|
            flow_trigger = build_software_factory_trigger([true], operator: operator)

            expect(flow_trigger).not_to be_valid
            expect(flow_trigger.errors[:filter]).to include(
              format(
                s_('AICatalog|contains invalid %{field} operators for %{event_type}: %{operators}. ' \
                  'Allowed operators are: %{allowed_operators}'),
                field: 'software_factory_enabled', event_type: 'work_item', operators: operator,
                allowed_operators: 'in'))
          end
        end

        it 'rejects a value that is not a boolean', :aggregate_failures do
          flow_trigger = build_software_factory_trigger(['true', 1])

          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:filter]).to include(
            format(
              s_('AICatalog|contains invalid %{field} values for %{event_type}: %{values}. ' \
                'Allowed values are: %{allowed_values}'),
              field: 'software_factory_enabled', event_type: 'work_item', values: 'true, 1',
              allowed_values: 'true, false'))
        end

        it 'rejects a blank value', :aggregate_failures do
          flow_trigger = build_software_factory_trigger([nil])

          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:filter])
            .to include(format(s_('AICatalog|%{field} values for %{event_type} cannot be blank'),
              field: 'software_factory_enabled', event_type: 'work_item'))
        end

        it 'checks dap_software_factory for the project or its root namespace', :aggregate_failures do
          stub_feature_flags(dap_software_factory: create(:group))

          expect(build_software_factory_trigger([true])).not_to be_valid

          stub_feature_flags(dap_software_factory: project)

          expect(build_software_factory_trigger([true])).to be_valid

          stub_feature_flags(dap_software_factory: project.root_ancestor)

          expect(build_software_factory_trigger([true])).to be_valid
        end

        it 'checks dap_software_factory for the group of a group trigger', :aggregate_failures do
          group_trigger = build(:ai_flow_trigger, :for_inheritance_consumer,
            group: project.root_ancestor,
            event_types: [::Ai::FlowTrigger::EVENT_TYPES[:work_item]],
            filter: software_factory_filter([true]))

          stub_feature_flags(dap_software_factory: project)

          expect(group_trigger).not_to be_valid
          expect(group_trigger.errors[:filter])
            .to include(format(s_('AICatalog|%{field} rules for %{event_type} are not available'),
              field: 'software_factory_enabled', event_type: 'work_item'))

          stub_feature_flags(dap_software_factory: project.root_ancestor)

          expect(group_trigger).to be_valid
        end

        it 'rejects the rule without raising when the trigger has no container', :aggregate_failures do
          stub_feature_flags(dap_software_factory: project.root_ancestor)

          flow_trigger = build_software_factory_trigger([true])
          flow_trigger.project = nil

          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:filter])
            .to include(format(s_('AICatalog|%{field} rules for %{event_type} are not available'),
              field: 'software_factory_enabled', event_type: 'work_item'))
        end

        context 'when dap_software_factory is disabled' do
          let(:unavailable_error) do
            format(s_('AICatalog|%{field} rules for %{event_type} are not available'),
              field: 'software_factory_enabled', event_type: 'work_item')
          end

          before do
            stub_feature_flags(dap_software_factory: false)
          end

          # Stores the rule as before the flag went off.
          def stored_software_factory_trigger(value)
            flow_trigger = create(:ai_flow_trigger,
              project: project,
              event_types: [::Ai::FlowTrigger::EVENT_TYPES[:work_item]])
            flow_trigger.update_column(:filter, software_factory_filter(value))

            flow_trigger.reload
          end

          it 'rejects a new rule', :aggregate_failures do
            flow_trigger = build_software_factory_trigger([true])

            expect(flow_trigger).not_to be_valid
            expect(flow_trigger.errors[:filter]).to include(unavailable_error)
          end

          it 'allows other edits of a trigger with a stored rule' do
            flow_trigger = stored_software_factory_trigger([true])

            flow_trigger.active = false

            expect(flow_trigger).to be_valid
          end

          it 'allows the removal of a stored rule' do
            flow_trigger = stored_software_factory_trigger([true])

            flow_trigger.filter = {
              'work_item' => { 'rules' => [{ 'field' => 'action', 'operator' => 'in', 'value' => ['created'] }] }
            }

            expect(flow_trigger).to be_valid
          end

          it 'rejects a rule that moves from an event type without a field allowlist', :aggregate_failures do
            flow_trigger = create(:ai_flow_trigger,
              project: project,
              event_types: [::Ai::FlowTrigger::EVENT_TYPES[:mention]],
              filter: {
                'mention' => {
                  'rules' => [{ 'field' => 'software_factory_enabled', 'operator' => 'in', 'value' => [true] }]
                }
              })

            flow_trigger.assign_attributes(
              event_types: [::Ai::FlowTrigger::EVENT_TYPES[:work_item]],
              filter: software_factory_filter([true]))

            expect(flow_trigger).not_to be_valid
            expect(flow_trigger.errors[:filter]).to contain_exactly(unavailable_error)
          end

          it 'rejects a change of a stored rule', :aggregate_failures do
            flow_trigger = stored_software_factory_trigger([true])

            flow_trigger.filter = software_factory_filter([false])

            expect(flow_trigger).not_to be_valid
            expect(flow_trigger.errors[:filter]).to include(unavailable_error)
          end
        end
      end

      context 'with a merge request field rule' do
        using RSpec::Parameterized::TableSyntax

        def merge_request_field_filter(value, operator: 'in')
          { event_type_key => { 'rules' => [{ 'field' => field, 'operator' => operator, 'value' => value }] } }
        end

        def build_merge_request_field_trigger(value, operator: 'in')
          build(:ai_flow_trigger,
            project: project,
            event_types: [::Ai::FlowTrigger::EVENT_TYPES[event_type_key.to_sym]],
            filter: merge_request_field_filter(value, operator: operator))
        end

        where(:event_type_key, :field) do
          'merge_request'               | 'created_by_flow'
          'merge_request'               | 'draft'
          'merge_request_code_conflict' | 'created_by_flow'
          'merge_request_code_conflict' | 'draft'
          'merge_request_ready'         | 'created_by_flow'
          'merge_request_ready'         | 'draft'
          'merge_request'               | 'closes_blocking_work_item'
          'merge_request_code_conflict' | 'closes_blocking_work_item'
          'merge_request_ready'         | 'closes_blocking_work_item'
        end

        with_them do
          it 'allows the in operator with true or false', :aggregate_failures do
            expect(build_merge_request_field_trigger([true])).to be_valid
            expect(build_merge_request_field_trigger([false])).to be_valid
          end

          it 'rejects the other operators', :aggregate_failures do
            %w[eq ne gt lt contains not_contains not_in].each do |operator|
              flow_trigger = build_merge_request_field_trigger([true], operator: operator)

              expect(flow_trigger).not_to be_valid
              expect(flow_trigger.errors[:filter]).to include(
                format(
                  s_('AICatalog|contains invalid %{field} operators for %{event_type}: %{operators}. ' \
                    'Allowed operators are: %{allowed_operators}'),
                  field: field, event_type: event_type_key, operators: operator, allowed_operators: 'in'))
            end
          end

          it 'rejects a value that is not a boolean', :aggregate_failures do
            flow_trigger = build_merge_request_field_trigger(['true', 1])

            expect(flow_trigger).not_to be_valid
            expect(flow_trigger.errors[:filter]).to include(
              format(
                s_('AICatalog|contains invalid %{field} values for %{event_type}: %{values}. ' \
                  'Allowed values are: %{allowed_values}'),
                field: field, event_type: event_type_key, values: 'true, 1', allowed_values: 'true, false'))
          end

          it 'rejects a blank value', :aggregate_failures do
            flow_trigger = build_merge_request_field_trigger([nil])

            expect(flow_trigger).not_to be_valid
            expect(flow_trigger.errors[:filter]).to include(
              format(s_('AICatalog|%{field} values for %{event_type} cannot be blank'),
                field: field, event_type: event_type_key)
            )
          end

          context 'when dap_software_factory is disabled' do
            before do
              stub_feature_flags(dap_software_factory: false)
            end

            it 'rejects a new rule', :aggregate_failures do
              flow_trigger = build_merge_request_field_trigger([true])

              expect(flow_trigger).not_to be_valid
              expect(flow_trigger.errors[:filter]).to include(
                format(s_('AICatalog|%{field} rules for %{event_type} are not available'),
                  field: field, event_type: event_type_key)
              )
            end

            it 'allows other edits of a trigger with a stored rule' do
              flow_trigger = create(:ai_flow_trigger,
                project: project,
                event_types: [::Ai::FlowTrigger::EVENT_TYPES[event_type_key.to_sym]])
              flow_trigger.update_column(:filter, merge_request_field_filter([true]))
              flow_trigger.reload

              flow_trigger.active = false

              expect(flow_trigger).to be_valid
            end
          end
        end

        it 'rejects the action field for merge_request_code_conflict', :aggregate_failures do
          flow_trigger = build(:ai_flow_trigger,
            project: project,
            event_types: [::Ai::FlowTrigger::EVENT_TYPES[:merge_request_code_conflict]],
            filter: {
              'merge_request_code_conflict' => {
                'rules' => [{ 'field' => 'action', 'operator' => 'in', 'value' => ['code_conflict'] }]
              }
            })

          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:filter]).to include(
            format(
              s_('AICatalog|contains invalid fields for %{event_type}: %{fields}. ' \
                'Allowed fields are: %{allowed_fields}'),
              event_type: 'merge_request_code_conflict', fields: 'action',
              allowed_fields: 'created_by_flow, draft, closes_blocking_work_item'))
        end

        context 'when dap_software_factory is disabled and the change copies a stored rule to another event type' do
          let(:draft_rule) { { 'field' => 'draft', 'operator' => 'in', 'value' => [false] } }

          # Stores the rule as before the flag went off.
          def stored_draft_trigger(event_type_key)
            flow_trigger = create(:ai_flow_trigger,
              project: project,
              event_types: [::Ai::FlowTrigger::EVENT_TYPES[event_type_key.to_sym]])
            flow_trigger.update_column(:filter, { event_type_key => { 'rules' => [draft_rule] } })
            flow_trigger.reload
          end

          def add_merge_conflict(flow_trigger, conflict_rule)
            flow_trigger.assign_attributes(
              event_types: ::Ai::FlowTrigger::EVENT_TYPES.values_at(:merge_request, :merge_request_code_conflict),
              filter: {
                'merge_request' => { 'rules' => [draft_rule] },
                'merge_request_code_conflict' => { 'rules' => [conflict_rule] }
              })
          end

          before do
            stub_feature_flags(dap_software_factory: false)
          end

          it 'allows the same rule under the new event type' do
            flow_trigger = stored_draft_trigger('merge_request')

            add_merge_conflict(flow_trigger, draft_rule)

            expect(flow_trigger).to be_valid
          end

          it 'rejects another value under the new event type', :aggregate_failures do
            flow_trigger = stored_draft_trigger('merge_request')

            add_merge_conflict(flow_trigger, draft_rule.merge('value' => [true]))

            expect(flow_trigger).not_to be_valid
            expect(flow_trigger.errors[:filter])
              .to contain_exactly(format(s_('AICatalog|%{field} rules for %{event_type} are not available'),
                field: 'draft', event_type: 'merge_request_code_conflict'))
          end

          it 'allows a rule that moves from merge_request_code_conflict to merge_request' do
            flow_trigger = stored_draft_trigger('merge_request_code_conflict')

            flow_trigger.assign_attributes(
              event_types: [::Ai::FlowTrigger::EVENT_TYPES[:merge_request]],
              filter: { 'merge_request' => { 'rules' => [draft_rule] } })

            expect(flow_trigger).to be_valid
          end

          it 'rejects a rule that moves from an event type without a field allowlist', :aggregate_failures do
            flow_trigger = create(:ai_flow_trigger,
              project: project,
              event_types: [::Ai::FlowTrigger::EVENT_TYPES[:mention]],
              filter: { 'mention' => { 'rules' => [draft_rule] } })

            flow_trigger.assign_attributes(
              event_types: [::Ai::FlowTrigger::EVENT_TYPES[:merge_request]],
              filter: { 'merge_request' => { 'rules' => [draft_rule] } })

            expect(flow_trigger).not_to be_valid
            expect(flow_trigger.errors[:filter]).to contain_exactly(
              format(s_('AICatalog|%{field} rules for %{event_type} are not available'),
                field: 'draft', event_type: 'merge_request')
            )
          end
        end

        context 'with a merge request field for another event type' do
          def build_work_item_draft_trigger(operator)
            build(:ai_flow_trigger,
              project: project,
              event_types: [::Ai::FlowTrigger::EVENT_TYPES[:work_item]],
              filter: {
                'work_item' => { 'rules' => [{ 'field' => 'draft', 'operator' => operator, 'value' => [true] }] }
              })
          end

          it 'reports only the invalid field, not the operator', :aggregate_failures do
            flow_trigger = build_work_item_draft_trigger('not_in')

            expect(flow_trigger).not_to be_valid
            expect(flow_trigger.errors[:filter])
              .to contain_exactly(a_string_starting_with('contains invalid fields for work_item: draft.'))
          end

          it 'reports only the invalid field when dap_software_factory is disabled', :aggregate_failures do
            stub_feature_flags(dap_software_factory: false)

            flow_trigger = build_work_item_draft_trigger('in')

            expect(flow_trigger).not_to be_valid
            expect(flow_trigger.errors[:filter])
              .to contain_exactly(a_string_starting_with('contains invalid fields for work_item: draft.'))
          end
        end
      end
    end

    describe 'user_is_service_account' do
      it 'rejects regular user' do
        regular_user = create(:user)
        flow_trigger = build(:ai_flow_trigger, project: project, user: regular_user)

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:user]).to include(s_('AICatalog|must be a service account'))
      end
    end

    describe 'goals' do
      let(:mention) { [::Ai::FlowTrigger::EVENT_TYPES[:mention]] }

      def unused_event_type_error(event_types)
        format(
          s_('AICatalog|Instructions cannot be set for an event type the trigger does not use: %{event_types}.'),
          event_types: event_types
        )
      end

      it 'rejects a goal on a flow that does not accept one' do
        flow_trigger = build_consumer_trigger(foundational_item, :with_goals)
        expected = ::Ai::Catalog::FoundationalFlow.code_review_v1.translated_display_name

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:base]).to include(
          format(s_('AICatalog|Instructions cannot be set for the %{flow_name} flow.'), flow_name: expected)
        )
      end

      it 'accepts a goal on a custom flow' do
        expect(build_consumer_trigger(custom_item, :with_goals)).to be_valid
      end

      it 'accepts a goal on an external agent' do
        expect(build_consumer_trigger(external_agent_item, :with_goals)).to be_valid
      end

      it 'accepts a goal on a configuration path trigger' do
        expect(build(:ai_flow_trigger, :with_goals, project: project, config_path: 'path/to/config.yml')).to be_valid
      end

      it 'leaves a trigger on an unsupported flow valid when no goal is set' do
        expect(build_consumer_trigger(foundational_item)).to be_valid
      end

      # An item that is not a flow has no name for the goal error to report.
      it 'refuses a goal on an item that is not a flow without raising' do
        flow_trigger = build(:ai_flow_trigger, :for_catalog_consumer, :with_goals, project: project,
          ai_catalog_item_consumer: create(:ai_catalog_item_consumer, project: project,
            item: create(:ai_catalog_agent, :public)))

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:base]).to include(s_('AICatalog|The selected item is not a flow'))
      end

      it 'rejects a goal for an event type the trigger does not listen to' do
        flow_trigger = build(:ai_flow_trigger, project: project, event_types: mention,
          goals: { 'assign' => 'Triage this issue.' })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:base]).to contain_exactly(unused_event_type_error('assign'))
      end

      it 'rejects every goal when the event type id is unknown' do
        flow_trigger = build(:ai_flow_trigger, project: project, event_types: [99],
          goals: { 'mention' => 'Summarise this.' })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:base]).to contain_exactly(unused_event_type_error('mention'))
      end

      # The mutation sends errors.full_messages, so a :base sentence and a schema
      # error on the attribute have to arrive in one list.
      it 'reports goal errors from both surfaces in full_messages' do
        flow_trigger = build_consumer_trigger(foundational_item, :with_goals)
        flow_trigger.goals = { 'assign' => 'x' * 4097 }

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors.full_messages).to contain_exactly(
          a_string_matching(/is greater than: 4096/),
          format(
            s_('AICatalog|Instructions cannot be set for the %{flow_name} flow.'),
            flow_name: ::Ai::Catalog::FoundationalFlow.code_review_v1.translated_display_name
          )
        )
      end

      it 'rejects a goal longer than the schema allows' do
        flow_trigger = build(:ai_flow_trigger, project: project, event_types: mention,
          goals: { 'mention' => 'x' * 4097 })

        expect(flow_trigger).not_to be_valid
        expect(flow_trigger.errors[:goals]).to include('string length at `/mention` is greater than: 4096')
      end

      it 'accepts a goal at the maximum length' do
        flow_trigger = build(:ai_flow_trigger, project: project, event_types: mention,
          goals: { 'mention' => 'x' * 4096 })

        expect(flow_trigger).to be_valid
      end

      describe 'normalisation' do
        it 'strips surrounding whitespace' do
          flow_trigger = build(:ai_flow_trigger, project: project, event_types: mention,
            goals: { 'mention' => '  Summarise this.  ' })
          flow_trigger.validate

          expect(flow_trigger.goals).to eq({ 'mention' => 'Summarise this.' })
        end

        # Otherwise a blank value persists as a second, meaningless "unset" state.
        it 'drops blank and whitespace-only goals' do
          flow_trigger = build(:ai_flow_trigger, project: project, event_types: mention,
            goals: { 'mention' => '   ' })
          flow_trigger.validate

          expect(flow_trigger.goals).to eq({})
        end

        it 'keeps a non-string value so the schema rejects it' do
          flow_trigger = build(:ai_flow_trigger, project: project, event_types: mention,
            goals: { 'mention' => false })

          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:goals]).to include('value at `/mention` is not a string')
        end

        it 'treats nil as no goals' do
          flow_trigger = build(:ai_flow_trigger, project: project, event_types: mention)
          flow_trigger.goals = nil

          expect(flow_trigger).to be_valid
          expect(flow_trigger.goals).to eq({})
        end

        it 'leaves a non-hash value for the schema to reject' do
          flow_trigger = build(:ai_flow_trigger, project: project, event_types: mention)
          flow_trigger.goals = 'Summarise this.'

          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:goals]).to include('value at root is not an object')
        end

        # The jsonb attribute casts through JSON, so a symbol key arrives as a string.
        it 'stores a symbol key as a string' do
          flow_trigger = build(:ai_flow_trigger, project: project, event_types: mention)
          flow_trigger.goals = { mention: 'Summarise this.' }

          expect(flow_trigger).to be_valid
          expect(flow_trigger.goals).to eq({ 'mention' => 'Summarise this.' })
        end

        it 'lets a blank goal pass the unsupported-flow check' do
          flow_trigger = build_consumer_trigger(foundational_item)
          flow_trigger.goals = { 'mention' => '' }

          expect(flow_trigger).to be_valid
        end
      end
    end

    describe 'exactly_one_config_source' do
      let_it_be(:item_consumer) do
        create(:ai_catalog_item_consumer, :child_item_consumer, project: project, item: create(:ai_catalog_flow))
      end

      context 'when using config_path only' do
        it 'is valid' do
          flow_trigger = build(:ai_flow_trigger, project: project, config_path: 'path/to/config.yml')

          expect(flow_trigger).to be_valid
        end
      end

      context 'when using ai_catalog_item_consumer only' do
        it 'is valid' do
          flow_trigger =
            build(:ai_flow_trigger, :for_catalog_consumer, project: project, ai_catalog_item_consumer: item_consumer)

          expect(flow_trigger).to be_valid
        end
      end

      context 'when using both config_path and ai_catalog_item_consumer' do
        it 'is invalid' do
          error_message = 'Exactly one of config_path, ai_catalog_item_consumer must be present'
          flow_trigger = build(:ai_flow_trigger,
            project: project,
            config_path: 'path/to/config.yml',
            ai_catalog_item_consumer: item_consumer)

          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:base]).to include(error_message)
        end
      end

      context 'when using neither config_path nor ai_catalog_item_consumer' do
        it 'is invalid' do
          error_message = 'Exactly one of config_path, ai_catalog_item_consumer must be present'
          flow_trigger = build(:ai_flow_trigger, config_path: nil)

          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:base]).to include(error_message)
        end
      end
    end

    describe 'supported_events_match_foundational_flow' do
      let_it_be(:item) { create(:ai_catalog_flow, :public, foundational_flow_reference: 'fix_pipeline/v1') }
      let(:item_consumer) { create(:ai_catalog_item_consumer, :child_item_consumer, project: project, item: item) }

      context 'when event types and filter keys match supported events' do
        it 'is valid' do
          flow_trigger = build(:ai_flow_trigger,
            :for_catalog_consumer,
            project: project,
            ai_catalog_item_consumer: item_consumer,
            event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
            filter: { 'pipeline_hooks' => { 'match' => 'all', 'rules' => [] } })

          expect(flow_trigger).to be_valid
        end
      end

      context 'when event types are not supported by the foundational flow' do
        it 'is invalid' do
          flow_trigger = build(:ai_flow_trigger,
            project: project,
            config_path: nil,
            ai_catalog_item_consumer: item_consumer,
            event_types: [::Ai::FlowTrigger::EVENT_TYPES[:mention]])

          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:event_types]).to include(
            s_('AICatalog|include some types that this foundational flow does not support')
          )
        end
      end

      context 'when filter contains unsupported event type keys' do
        it 'is invalid' do
          flow_trigger = build(:ai_flow_trigger,
            :for_catalog_consumer,
            project: project,
            ai_catalog_item_consumer: item_consumer,
            event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
            filter: { 'mention' => { 'match' => 'all', 'rules' => [] } })

          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:filter]).to include(
            format(
              s_('AICatalog|contains filters for event types that this foundational flow does not support: ' \
                '%{event_types}'),
              event_types: 'mention')
          )
        end
      end

      context 'when the foundational flow has no supported_events' do
        let(:item) { create(:ai_catalog_flow, :public, foundational_flow_reference: 'code_review/v1') }

        it 'allows any event types and filter keys' do
          flow_trigger = build(:ai_flow_trigger,
            :for_catalog_consumer,
            project: project,
            ai_catalog_item_consumer: item_consumer,
            event_types: [::Ai::FlowTrigger::EVENT_TYPES[:mention]],
            filter: { 'mention' => { 'match' => 'all', 'rules' => [] } })

          expect(flow_trigger).to be_valid
        end
      end

      context 'when the foundational flow disallows events' do
        using RSpec::Parameterized::TableSyntax

        where(:foundational_flow_reference) do
          %w[resolve_sast_vulnerability/v1 sast_fp_detection/v1 secrets_fp_detection/v1]
        end

        with_them do
          let(:item) { create(:ai_catalog_flow, :public, foundational_flow_reference: foundational_flow_reference) }

          it 'is invalid when event_types are present' do
            flow_trigger = build(:ai_flow_trigger,
              :for_catalog_consumer,
              project: project,
              ai_catalog_item_consumer: item_consumer,
              event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]])

            expect(flow_trigger).not_to be_valid
            expect(flow_trigger.errors[:event_types]).to include(
              s_('AICatalog|include some types that this foundational flow does not support')
            )
          end
        end
      end

      context 'when the foundational flow reference does not match a defined flow' do
        let(:item) { create(:ai_catalog_flow, :public, foundational_flow_reference: 'unknown/v1') }

        it 'allows any event types' do
          flow_trigger = build(:ai_flow_trigger,
            :for_catalog_consumer,
            project: project,
            ai_catalog_item_consumer: item_consumer,
            event_types: [::Ai::FlowTrigger::EVENT_TYPES[:mention]])

          expect(flow_trigger).to be_valid
        end
      end

      context 'when the item is not a foundational flow' do
        let(:item) { create(:ai_catalog_flow) }

        it 'allows any event types and filter keys' do
          flow_trigger = build(:ai_flow_trigger,
            :for_catalog_consumer,
            project: project,
            ai_catalog_item_consumer: item_consumer,
            event_types: [::Ai::FlowTrigger::EVENT_TYPES[:mention]])

          expect(flow_trigger).to be_valid
        end
      end
    end

    describe 'catalog_item_valid' do
      let(:item_consumer) { create(:ai_catalog_item_consumer, project: project, item: item) }

      let(:item) { create(:ai_catalog_flow) }

      context 'when item consumer project does not match the project' do
        let(:project) { create(:project) }

        it 'is invalid' do
          error_message = 'Exactly one of config_path, ai_catalog_item_consumer must be present'
          flow_trigger = build(:ai_flow_trigger, project: project, ai_catalog_item_consumer: item_consumer)

          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:base]).to include(error_message)
        end
      end

      context 'when item is not a flow' do
        let(:item) { create(:ai_catalog_agent) }

        it 'is invalid' do
          flow_trigger = build(:ai_flow_trigger, project: project, ai_catalog_item_consumer: item_consumer)

          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:base]).to include(s_('AICatalog|The selected item is not a flow'))
        end
      end
    end

    context 'when ai_catalog_item_consumer is nil' do
      subject(:flow_trigger) do
        build(:ai_flow_trigger, project: project, ai_catalog_item_consumer: nil)
      end

      it { is_expected.to validate_presence_of(:user) }
    end

    context 'when ai_catalog_item_consumer is present' do
      let_it_be(:ai_catalog_item_consumer) { create(:ai_catalog_item_consumer, :child_item_consumer, project: project) }

      subject(:flow_trigger) do
        build(
          :ai_flow_trigger, :for_catalog_consumer, project: project, ai_catalog_item_consumer: ai_catalog_item_consumer
        )
      end

      it { is_expected.to validate_absence_of(:user) }
      it { is_expected.to be_valid }

      context 'when ai_catalog_item_consumer does not have an active service account' do
        let_it_be(:ai_catalog_item_consumer) { create(:ai_catalog_item_consumer, project:) }

        it 'is invalid' do
          expect(flow_trigger).not_to be_valid
          expect(flow_trigger.errors[:ai_catalog_item_consumer_id])
            .to include(s_('AICatalog|must have an active service account'))
        end
      end
    end
  end

  describe '#foundational_flow' do
    subject(:foundational_flow) { trigger.foundational_flow }

    context 'when flow trigger has a catalog item consumer with a foundational flow' do
      let(:item) { create(:ai_catalog_flow, :public, foundational_flow_reference: 'fix_pipeline/v1') }
      let(:item_consumer) { create(:ai_catalog_item_consumer, project: project, item: item) }
      let(:trigger) do
        build(:ai_flow_trigger, project: project, config_path: nil, ai_catalog_item_consumer: item_consumer,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]])
      end

      it { is_expected.to eq(::Ai::Catalog::FoundationalFlow.fix_pipeline_v1) }
    end

    context 'when flow trigger has no catalog item consumer' do
      let(:trigger) { build(:ai_flow_trigger, project: project, config_path: 'path/to/config.yml') }

      it { is_expected.to be_nil }
    end

    context 'when catalog item has no foundational flow reference' do
      let(:item) { create(:ai_catalog_flow) }
      let(:item_consumer) { create(:ai_catalog_item_consumer, project: project, item: item) }
      let(:trigger) do
        build(:ai_flow_trigger, project: project, config_path: nil, ai_catalog_item_consumer: item_consumer)
      end

      it { is_expected.to be_nil }
    end
  end

  describe '#developer_flow?' do
    it 'is true for a flow trigger of Duo Developer' do
      trigger = build_stubbed(:ai_flow_trigger)
      allow(trigger).to receive(:foundational_flow).and_return(::Ai::Catalog::FoundationalFlow.developer_v1)

      expect(trigger.developer_flow?).to be(true)
    end

    it 'is false for a flow trigger of another foundational flow' do
      trigger = build_stubbed(:ai_flow_trigger)
      allow(trigger).to receive(:foundational_flow).and_return(::Ai::Catalog::FoundationalFlow.code_review_v1)

      expect(trigger.developer_flow?).to be(false)
    end

    it 'is false for a flow trigger without a foundational flow' do
      expect(build_stubbed(:ai_flow_trigger).developer_flow?).to be(false)
    end
  end

  describe '#goal_supported?' do
    using RSpec::Parameterized::TableSyntax

    let(:config_path_trigger) { build(:ai_flow_trigger, project: project, config_path: 'path/to/config.yml') }
    let(:custom_flow_trigger) { build_consumer_trigger(custom_item) }
    let(:external_agent_trigger) { build_consumer_trigger(external_agent_item) }
    let(:maintained_agent_trigger) { build_consumer_trigger(maintained_external_agent_item) }
    let(:foundational_flow_trigger) { build_consumer_trigger(foundational_item) }

    where(:trigger, :supported) do
      ref(:config_path_trigger)         | true
      ref(:custom_flow_trigger)         | true
      ref(:external_agent_trigger)      | true
      ref(:maintained_agent_trigger)    | true
      ref(:foundational_flow_trigger)   | false
    end

    with_them do
      it { expect(trigger.goal_supported?).to be(supported) }
    end

    # Stubs the item, not the globally cached FoundationalFlow definition, which
    # would leak the double into every later spec file.
    it 'is true once the flow opts in' do
      flow_trigger = build_consumer_trigger(foundational_item)
      allow(flow_trigger.ai_catalog_item_consumer.item).to receive(:accepts_trigger_goal?).and_return(true)

      expect(flow_trigger.goal_supported?).to be(true)
    end
  end

  describe '#stored_goal_for' do
    let(:trigger) { build(:ai_flow_trigger, :with_goals, project: project) }

    it 'returns the goal stored for that event type' do
      expect(trigger.stored_goal_for(:assign)).to eq('Triage this issue and add a severity label.')
      expect(trigger.stored_goal_for('assign')).to eq('Triage this issue and add a severity label.')
    end

    it 'returns nil for an event type with no goal of its own' do
      expect(trigger.stored_goal_for(:mention)).to be_nil
    end
  end

  describe '#leaf_rules' do
    let(:status_rule) { { 'field' => 'status.name', 'operator' => 'in', 'value' => ['In progress'] } }
    let(:action_rule) { { 'field' => 'action', 'operator' => 'in', 'value' => ['created'] } }

    def nest(rule, levels)
      levels.times.reduce(rule) { |nested, _| { 'type' => 'group', 'match' => 'all', 'rules' => [nested] } }
    end

    def leaf_rules_of(rules)
      build(:ai_flow_trigger, filter: { 'work_item' => { 'match' => 'all', 'rules' => rules } }).leaf_rules('work_item')
    end

    it 'returns the rules of a flat filter' do
      expect(leaf_rules_of([action_rule, status_rule])).to eq([action_rule, status_rule])
    end

    it 'returns the rules of nested rule groups' do
      expect(leaf_rules_of([action_rule, nest(status_rule, 1)])).to eq([action_rule, status_rule])
    end

    it 'returns the rules at MAX_DEPTH, and skips the rules below it' do
      expect(leaf_rules_of([nest(status_rule, Gitlab::FilterEvaluator::MAX_DEPTH - 1)])).to eq([status_rule])
      expect(leaf_rules_of([nest(status_rule, Gitlab::FilterEvaluator::MAX_DEPTH)])).to be_empty
    end

    it 'returns no rules for a missing event type or a missing filter' do
      expect(build(:ai_flow_trigger, filter: {}).leaf_rules('work_item')).to eq([])
      expect(build(:ai_flow_trigger, filter: nil).leaf_rules('work_item')).to eq([])
    end

    it 'reads the given filter instead of the current one' do
      trigger = build(:ai_flow_trigger, filter: {})

      expect(trigger.leaf_rules('work_item', { 'work_item' => { 'rules' => [status_rule] } })).to eq([status_rule])
    end
  end

  describe 'on-finish settings' do
    let(:trigger) { build(:ai_flow_trigger, project: project) }

    it 'strips the status and stores a blank one as nil' do
      trigger.status_on_finish = '  In review  '
      expect(trigger.status_on_finish).to eq('In review')

      trigger.status_on_finish = '   '
      expect(trigger.status_on_finish).to be_nil
    end

    it { expect(trigger).to validate_length_of(:status_on_finish).is_at_most(255) }

    describe '#applies_on_finish?' do
      it 'is false by default' do
        expect(trigger.applies_on_finish?).to be(false)
      end

      it 'is true with a status or with ready merge requests' do
        expect(build(:ai_flow_trigger, status_on_finish: 'In review').applies_on_finish?).to be(true)
        expect(build(:ai_flow_trigger, ready_merge_requests_on_finish: true).applies_on_finish?).to be(true)
      end
    end

    describe 'Status changed action with statuses' do
      let(:error) do
        s_('AICatalog|On-finish settings require the work item event type with Status changed ' \
          'as its only action and at least one status.')
      end

      let(:event_types) { [::Ai::FlowTrigger::EVENT_TYPES[:work_item]] }
      let(:action_rule) { { 'field' => 'action', 'operator' => 'in', 'value' => ['status_changed'] } }
      let(:status_rule) { { 'field' => 'status.name', 'operator' => 'in', 'value' => ['Planning'] } }
      let(:filter) { { 'work_item' => { 'rules' => [action_rule, status_rule] } } }

      let(:trigger) do
        build(:ai_flow_trigger, project: project, event_types: event_types, filter: filter,
          status_on_finish: 'In review')
      end

      it 'accepts on-finish settings when Status changed is the only work item action and statuses are set' do
        expect(trigger).to be_valid
      end

      context 'with a match-any group next to the action and status rules' do
        let(:filter) do
          {
            'work_item' => {
              'rules' => [
                action_rule,
                status_rule,
                {
                  'type' => 'group',
                  'match' => 'any',
                  'rules' => [status_rule.merge('operator' => 'ne', 'value' => 'Done')]
                }
              ]
            }
          }
        end

        it { expect(trigger).to be_valid }
      end

      context 'with an explicit match-all scope' do
        let(:filter) { { 'work_item' => { 'match' => 'all', 'rules' => [action_rule, status_rule] } } }

        it { expect(trigger).to be_valid }
      end

      context 'with another event type next to the work item event type' do
        let(:event_types) { [::Ai::FlowTrigger::EVENT_TYPES[:mention], ::Ai::FlowTrigger::EVENT_TYPES[:work_item]] }

        it { expect(trigger).to be_valid }
      end

      context 'without the work item event type' do
        let(:event_types) { [::Ai::FlowTrigger::EVENT_TYPES[:mention]] }

        it 'rejects the settings' do
          expect(trigger).not_to be_valid
          expect(trigger.errors[:base]).to include(error)
        end
      end

      context 'with ready_merge_requests_on_finish only' do
        let(:trigger) do
          build(:ai_flow_trigger, project: project, event_types: event_types, filter: {},
            ready_merge_requests_on_finish: true)
        end

        it 'rejects the settings' do
          expect(trigger).not_to be_valid
          expect(trigger.errors[:base]).to include(error)
        end
      end

      # One top-level `in` rule per field, as the trigger form reads them, in a scope that matches all rules.
      # Each row changes one thing from the accepted filter.
      where(:case_name, :work_item_scope) do
        action = { 'field' => 'action', 'operator' => 'in', 'value' => ['status_changed'] }
        status = { 'field' => 'status.name', 'operator' => 'in', 'value' => ['Planning'] }
        both = action.merge('value' => %w[created status_changed])
        group = ->(rule) { { 'type' => 'group', 'rules' => [rule] } }

        [
          ['no work item filter', nil],
          ['Created next to Status changed', { 'rules' => [both, status] }],
          ['Created with a status rule', { 'rules' => [action.merge('value' => ['created']), status] }],
          ['a status rule only', { 'rules' => [status] }],
          ['Status changed without a status', { 'rules' => [action] }],
          ['a match-any scope', { 'match' => 'any', 'rules' => [action, status] }],
          ['an eq action rule', { 'rules' => [action.merge('operator' => 'eq'), status] }],
          ['a not_in action rule', { 'rules' => [action.merge('operator' => 'not_in'), status] }],
          ['two action rules', { 'rules' => [action, action, status] }],
          ['an action rule in a nested group', { 'rules' => [group.call(action), status] }],
          ['a not_in status rule', { 'rules' => [action, status.merge('operator' => 'not_in')] }],
          ['a status value that is not a list', { 'rules' => [action, status.merge('value' => 'Planning')] }],
          ['a status list without a string', { 'rules' => [action, status.merge('value' => [123])] }],
          ['two status rules', { 'rules' => [action, status, status] }],
          ['a status rule in a nested group', { 'rules' => [action, group.call(status)] }]
        ]
      end

      with_them do
        let(:filter) { work_item_scope ? { 'work_item' => work_item_scope } : {} }

        it 'rejects the settings' do
          expect(trigger).not_to be_valid
          expect(trigger.errors[:base]).to include(error)
        end
      end

      context 'with a malformed filter' do
        let(:filter) { [] }

        it 'rejects the settings without raising' do
          expect { trigger.valid? }.not_to raise_error
          expect(trigger.errors[:base]).to include(error)
        end
      end
    end

    it 'rejects a nil ready_merge_requests_on_finish' do
      trigger.ready_merge_requests_on_finish = nil

      expect(trigger).not_to be_valid
      expect(trigger.errors[:ready_merge_requests_on_finish]).to be_present
    end
  end

  describe '#foundational_flow_precondition' do
    subject(:foundational_flow) { trigger.foundational_flow_precondition }

    context 'when foundational flow has a precondition' do
      let(:item) { create(:ai_catalog_flow, :public, foundational_flow_reference: 'fix_pipeline/v1') }
      let(:item_consumer) { create(:ai_catalog_item_consumer, project: project, item: item) }
      let(:trigger) do
        build(:ai_flow_trigger, project: project, config_path: nil, ai_catalog_item_consumer: item_consumer,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]])
      end

      it { is_expected.to eq(::Ai::Catalog::FoundationalFlow.fix_pipeline_v1.precondition) }
    end

    context 'when there is no foundational flow' do
      let(:trigger) { build(:ai_flow_trigger, project: project, config_path: 'path/to/config.yml') }

      it { is_expected.to be_nil }
    end

    context 'when foundational flow has no precondition' do
      let(:item) { create(:ai_catalog_flow, :public, foundational_flow_reference: 'code_review/v1') }
      let(:item_consumer) { create(:ai_catalog_item_consumer, project: project, item: item) }
      let(:trigger) do
        build(:ai_flow_trigger, project: project, config_path: nil, ai_catalog_item_consumer: item_consumer)
      end

      it { is_expected.to be_nil }
    end
  end

  describe 'database constraints' do
    it 'has correct table name' do
      expect(described_class.table_name).to eq('ai_flow_triggers')
    end

    context 'when using loose foreign key on users.id' do
      it_behaves_like 'cleanup by a loose foreign key' do
        let(:lfk_column) { :user_id }
        let!(:model) { create(:ai_flow_trigger, project: project) }
        let!(:parent) { model.user }
      end
    end

    context 'when using loose foreign key on users.id for the autonomous service account' do
      it_behaves_like 'cleanup by a loose foreign key' do
        let(:lfk_column) { :autonomous_service_account_id }
        let!(:model) do
          create(:ai_flow_trigger, :for_catalog_consumer,
            event_types: [Ai::FlowTrigger::EVENT_TYPES[:scheduled]],
            autonomous_service_account: create(:service_account))
        end

        let!(:parent) { model.autonomous_service_account }
      end
    end

    context 'when using loose foreign key on projects.id' do
      it_behaves_like 'cleanup by a loose foreign key' do
        let!(:model) { create(:ai_flow_trigger, project: project) }
        let!(:parent) { model.project }
      end
    end
  end

  describe 'factory' do
    it 'creates a valid flow trigger' do
      flow_trigger = build(:ai_flow_trigger,
        project: project,
        user: user,
        description: 'Test flow trigger',
        event_types: [0])

      expect(flow_trigger).to be_valid
    end

    it 'can be created and persisted' do
      expect do
        create(:ai_flow_trigger,
          project: project,
          user: user,
          description: 'Test flow trigger',
          event_types: [0])
      end.to change { described_class.count }.by(1)
    end
  end

  describe 'event_types_are_valid validation' do
    it 'allows multiple valid event types' do
      valid_types = Ai::FlowTrigger::EVENT_TYPES.values - Ai::FlowTrigger::AUTONOMOUS_EVENT_TYPE_IDS
      flow_trigger = build(:ai_flow_trigger, project: project, event_types: valid_types)

      expect(flow_trigger).to be_valid
    end

    # The list above drops the autonomous types because they cannot be mixed,
    # not because they are invalid. security_policy has its own examples, as it
    # needs a flow that supports it.
    it 'allows an autonomous event type on its own' do
      flow_trigger = build(:ai_flow_trigger, :autonomous, project: project,
        event_types: [Ai::FlowTrigger::EVENT_TYPES[:scheduled]])

      expect(flow_trigger).to be_valid
    end

    it 'rejects invalid event types' do
      flow_trigger = build(:ai_flow_trigger, project: project, event_types: [99])

      expect(flow_trigger).not_to be_valid
      expect(flow_trigger.errors[:event_types]).to include(
        format(s_('AICatalog|include invalid types: %{event_types}'), event_types: '99')
      )
    end

    it 'rejects mixed valid and invalid event types' do
      flow_trigger = build(:ai_flow_trigger, project: project, event_types: [0, 99, 100])

      expect(flow_trigger).not_to be_valid
      expect(flow_trigger.errors[:event_types]).to include(
        format(s_('AICatalog|include invalid types: %{event_types}'), event_types: '99, 100')
      )
    end
  end

  describe 'timestamps' do
    let_it_be_with_reload(:flow_trigger) do
      create(:ai_flow_trigger, project: project, user: user, description: 'Test flow trigger')
    end

    it 'sets created_at and updated_at on creation' do
      expect(flow_trigger.created_at).to be_present
      expect(flow_trigger.updated_at).to be_present
    end

    it 'updates updated_at on modification' do
      original_updated_at = flow_trigger.updated_at

      travel_to(1.minute.from_now) do
        flow_trigger.update!(description: 'Updated description')

        expect(flow_trigger.updated_at).to be > original_updated_at
      end
    end
  end

  describe '.registered_for?' do
    let_it_be(:project) { create(:project) }
    let_it_be(:service_account) { create(:service_account) }

    context 'when project_id is nil' do
      it 'returns false' do
        expect(described_class.registered_for?(nil, :work_item)).to be false
      end
    end

    context 'when no flow triggers exist for the project' do
      it 'returns false' do
        expect(described_class.registered_for?(project.id, :work_item)).to be false
      end
    end

    context 'when a flow trigger exists but for a different event type' do
      before do
        create(:ai_flow_trigger, project: project, user: service_account,
          event_types: [described_class::EVENT_TYPES[:mention]])
      end

      it 'returns false' do
        expect(described_class.registered_for?(project.id, :work_item)).to be false
      end
    end

    context 'when a matching flow trigger exists' do
      before do
        create(:ai_flow_trigger, project: project, user: service_account,
          event_types: [described_class::EVENT_TYPES[:work_item]])
      end

      it 'returns true' do
        expect(described_class.registered_for?(project.id, :work_item)).to be true
      end
    end

    context 'when the only matching flow trigger is inactive' do
      before do
        create(:ai_flow_trigger, :inactive, project: project, user: service_account,
          event_types: [described_class::EVENT_TYPES[:work_item]])
      end

      it 'returns false' do
        expect(described_class.registered_for?(project.id, :work_item)).to be false
      end
    end

    context 'when project_id does not exist' do
      it 'returns false' do
        expect(described_class.registered_for?(non_existing_record_id, :work_item)).to be false
      end
    end

    context 'when a trigger is inherited from the root group' do
      let_it_be(:root_group) { create(:group) }
      let_it_be(:subgroup_project) { create(:project, group: create(:group, parent: root_group)) }
      let_it_be(:group_trigger) do
        create(:ai_flow_trigger, :for_inheritance_consumer, group: root_group,
          event_types: [described_class::EVENT_TYPES[:work_item]])
      end

      it 'returns true for a project in a subgroup using a single query' do
        expect do
          expect(described_class.registered_for?(subgroup_project.id, :work_item)).to be true
        end.not_to exceed_query_limit(1)
      end

      it 'returns false for a project outside the root group', :aggregate_failures do
        expect(described_class.registered_for?(create(:project, :in_group).id, :work_item)).to be false
        expect(described_class.registered_for?(project.id, :work_item)).to be false
      end

      it 'returns false when the group trigger is for a different event type' do
        expect(described_class.registered_for?(subgroup_project.id, :mention)).to be false
      end

      it 'returns false when the only group trigger is inactive' do
        inactive_group = create(:group)
        create(:ai_flow_trigger, :for_inheritance_consumer, :inactive, group: inactive_group,
          event_types: [described_class::EVENT_TYPES[:work_item]])

        expect(described_class.registered_for?(create(:project, group: inactive_group).id, :work_item)).to be false
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(ai_catalog_group_inherited_consumers: false)
        end

        it 'returns false' do
          expect(described_class.registered_for?(subgroup_project.id, :work_item)).to be false
        end

        it 'returns true when the project also has its own trigger' do
          create(:ai_flow_trigger, project: subgroup_project, user: service_account,
            event_types: [described_class::EVENT_TYPES[:work_item]])

          expect(described_class.registered_for?(subgroup_project.id, :work_item)).to be true
        end
      end
    end
  end

  describe '.own_and_inherited_by_project' do
    let_it_be(:root_group) { create(:group) }
    let_it_be(:project) { create(:project, group: create(:group, parent: root_group)) }
    let_it_be(:active_trigger) { create(:ai_flow_trigger, :for_inheritance_consumer, group: root_group) }
    let_it_be(:inactive_trigger) { create(:ai_flow_trigger, :for_inheritance_consumer, :inactive, group: root_group) }
    let_it_be(:own_trigger) { create(:ai_flow_trigger, project: project) }

    before_all do
      create(:ai_flow_trigger, :for_inheritance_consumer, group: create(:group))
    end

    it 'returns the own triggers and the active and inactive triggers of the root group only' do
      expect(described_class.own_and_inherited_by_project(project))
        .to contain_exactly(own_trigger, active_trigger, inactive_trigger)
    end

    it 'returns only the own triggers for a project in a user namespace' do
      user_project = create(:project)
      user_project_trigger = create(:ai_flow_trigger, project: user_project)

      expect(described_class.own_and_inherited_by_project(user_project)).to contain_exactly(user_project_trigger)
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(ai_catalog_group_inherited_consumers: false)
      end

      it 'returns only the own triggers' do
        expect(described_class.own_and_inherited_by_project(project)).to contain_exactly(own_trigger)
      end
    end
  end

  describe '.inherited_for_group' do
    let_it_be(:group) { create(:group) }

    it 'returns inheritance triggers for the group' do
      consumer = create(:ai_catalog_item_consumer, :inheritance, group: group)
      trigger = create(:ai_flow_trigger, :for_inheritance_consumer, group: group,
        ai_catalog_item_consumer: consumer)

      expect(described_class.inherited_for_group(group)).to contain_exactly(trigger)
    end

    it 'excludes triggers from a different group' do
      other_group = create(:group)
      consumer = create(:ai_catalog_item_consumer, :inheritance, group: other_group)
      create(:ai_flow_trigger, :for_inheritance_consumer, group: other_group,
        ai_catalog_item_consumer: consumer)

      expect(described_class.inherited_for_group(group)).to be_empty
    end

    it 'excludes direct (non-inheritance) consumers' do
      project = create(:project, group: group)
      create(:ai_flow_trigger, :for_catalog_consumer, project: project)

      expect(described_class.inherited_for_group(group)).to be_empty
    end
  end

  describe '.applicable_to_namespace' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group) }

    # Config-path trigger: SA referenced directly via user_id
    let_it_be(:config_trigger) do
      create(:ai_flow_trigger, project: project, event_types: [described_class::EVENT_TYPES[:mention]])
    end

    # Direct catalog consumer trigger: SA owned via parent item consumer
    let_it_be(:child_consumer) { create(:ai_catalog_item_consumer, :child_item_consumer, project: project) }
    let_it_be(:sa_direct) { child_consumer.parent_item_consumer.service_account }
    let_it_be(:direct_trigger) do
      create(:ai_flow_trigger, :for_catalog_consumer, project: project,
        ai_catalog_item_consumer: child_consumer,
        event_types: [described_class::EVENT_TYPES[:assign_reviewer]])
    end

    # Inheritance consumer trigger: SA owned via group-level inheritance consumer
    let_it_be(:inheritance_consumer) { create(:ai_catalog_item_consumer, :inheritance, group: group) }
    let_it_be(:sa_inheritance) { inheritance_consumer.service_account }
    let_it_be(:group_trigger) do
      create(:ai_flow_trigger, :for_inheritance_consumer, group: group,
        ai_catalog_item_consumer: inheritance_consumer,
        event_types: [described_class::EVENT_TYPES[:pipeline_hooks]])
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(ai_catalog_group_inherited_consumers: false)
      end

      it 'returns config-path and direct consumer triggers but not inherited' do
        expect(described_class.applicable_to_namespace(group))
          .to contain_exactly(config_trigger, direct_trigger)
      end
    end

    it 'returns all three trigger types' do
      expect(described_class.applicable_to_namespace(group))
        .to contain_exactly(config_trigger, direct_trigger, group_trigger)
    end

    it 'accepts pre-computed project_ids to avoid repeat queries' do
      result = described_class.applicable_to_namespace(group, project_ids: [project.id])

      expect(result).to contain_exactly(config_trigger, direct_trigger, group_trigger)
    end

    context 'when by_service_accounts is given' do
      it 'filters to config-path trigger by user_id' do
        result = described_class.applicable_to_namespace(group, by_service_accounts: [config_trigger.user])

        expect(result).to contain_exactly(config_trigger)
      end

      it 'filters to direct consumer trigger by parent consumer service account' do
        result = described_class.applicable_to_namespace(group, by_service_accounts: [sa_direct])

        expect(result).to contain_exactly(direct_trigger)
      end

      it 'filters to inheritance trigger by its consumer service account' do
        result = described_class.applicable_to_namespace(group, by_service_accounts: [sa_inheritance])

        expect(result).to contain_exactly(group_trigger)
      end
    end
  end

  describe '.applicable_to_project' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group) }

    # Config-path trigger
    let_it_be(:config_trigger) do
      create(:ai_flow_trigger, project: project, event_types: [described_class::EVENT_TYPES[:mention]])
    end

    # Direct catalog consumer trigger
    let_it_be(:child_consumer) { create(:ai_catalog_item_consumer, :child_item_consumer, project: project) }
    let_it_be(:sa_direct) { child_consumer.parent_item_consumer.service_account }
    let_it_be(:direct_trigger) do
      create(:ai_flow_trigger, :for_catalog_consumer, project: project,
        ai_catalog_item_consumer: child_consumer,
        event_types: [described_class::EVENT_TYPES[:assign_reviewer]])
    end

    # Inheritance consumer trigger
    let_it_be(:inheritance_consumer) { create(:ai_catalog_item_consumer, :inheritance, group: group) }
    let_it_be(:sa_inheritance) { inheritance_consumer.service_account }
    let_it_be(:group_trigger) do
      create(:ai_flow_trigger, :for_inheritance_consumer, group: group,
        ai_catalog_item_consumer: inheritance_consumer,
        event_types: [described_class::EVENT_TYPES[:pipeline_hooks]])
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(ai_catalog_group_inherited_consumers: false)
      end

      it 'returns config-path and direct consumer triggers but not inherited' do
        result = described_class.applicable_to_project(project)

        expect(result).to contain_exactly(config_trigger, direct_trigger)
      end
    end

    it 'returns all three trigger types' do
      result = described_class.applicable_to_project(project)

      expect(result).to contain_exactly(config_trigger, direct_trigger, group_trigger)
    end

    it 'filters by triggered_on event type' do
      result = described_class.applicable_to_project(project, triggered_on: :mention)

      expect(result).to contain_exactly(config_trigger)
    end

    context 'when by_service_accounts is given' do
      it 'filters to config-path trigger by user_id' do
        result = described_class.applicable_to_project(
          project, triggered_on: :mention, by_service_accounts: [config_trigger.user]
        )

        expect(result).to contain_exactly(config_trigger)
      end

      it 'filters to direct consumer trigger by parent consumer service account' do
        result = described_class.applicable_to_project(
          project, by_service_accounts: [sa_direct]
        )

        expect(result).to contain_exactly(direct_trigger)
      end

      it 'filters to inheritance trigger by its consumer service account' do
        result = described_class.applicable_to_project(
          project, by_service_accounts: [sa_inheritance]
        )

        expect(result).to contain_exactly(group_trigger)
      end

      it 'does not return inherited trigger when flag is off' do
        stub_feature_flags(ai_catalog_group_inherited_consumers: false)

        result = described_class.applicable_to_project(project, by_service_accounts: [sa_inheritance])

        expect(result).to be_empty
      end
    end

    context 'when container is not a Project' do
      it 'returns none' do
        expect(described_class.applicable_to_project(group)).to eq(described_class.none)
      end
    end
  end

  describe '.applicable_to_container' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group) }
    let_it_be(:project_trigger) do
      create(:ai_flow_trigger, project: project, event_types: [described_class::EVENT_TYPES[:mention]])
    end

    let_it_be(:inheritance_consumer) { create(:ai_catalog_item_consumer, :inheritance, group: group) }
    let_it_be(:group_trigger) do
      create(:ai_flow_trigger, :for_inheritance_consumer, group: group,
        ai_catalog_item_consumer: inheritance_consumer,
        event_types: [described_class::EVENT_TYPES[:mention]])
    end

    context 'when container is a Project' do
      it 'returns project triggers and inherited group triggers' do
        result = described_class.applicable_to_container(project)

        expect(result).to contain_exactly(project_trigger, group_trigger)
      end
    end

    context 'when container is a Namespace' do
      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(ai_catalog_group_inherited_consumers: false)
        end

        it 'returns only project triggers within the group' do
          expect(described_class.applicable_to_container(group)).to contain_exactly(project_trigger)
        end
      end

      context 'when the feature flag is enabled' do
        it 'returns project triggers and inherited group triggers' do
          expect(described_class.applicable_to_container(group)).to contain_exactly(project_trigger, group_trigger)
        end
      end

      context 'when container is a subgroup' do
        let_it_be(:subgroup) { create(:group, parent: group) }
        let_it_be(:project_in_subgroup) { create(:project, group: subgroup) }
        let_it_be(:subgroup_trigger) do
          create(:ai_flow_trigger, project: project_in_subgroup,
            event_types: [described_class::EVENT_TYPES[:mention]])
        end

        it 'returns triggers for subgroup projects and inherited triggers from root ancestor' do
          expect(described_class.applicable_to_container(subgroup))
            .to contain_exactly(subgroup_trigger, group_trigger)
        end
      end

      context 'when by_service_accounts is nil' do
        it 'returns project triggers and inherited group triggers' do
          expect(described_class.applicable_to_container(group, by_service_accounts: nil))
            .to contain_exactly(project_trigger, group_trigger)
        end
      end
    end

    context 'when container is neither a Project nor a Namespace' do
      it 'returns none' do
        expect(described_class.applicable_to_container("unexpected")).to be_empty
      end
    end
  end

  describe '.event_type_from_id' do
    it 'returns the event type symbol for a known id' do
      expect(described_class.event_type_from_id(0)).to eq(:mention)
      expect(described_class.event_type_from_id(1)).to eq(:assign)
      expect(described_class.event_type_from_id(2)).to eq(:assign_reviewer)
      expect(described_class.event_type_from_id(3)).to eq(:pipeline_hooks)
      expect(described_class.event_type_from_id(4)).to eq(:merge_request_ready)
      expect(described_class.event_type_from_id(5)).to eq(:merge_request_code_conflict)
      expect(described_class.event_type_from_id(6)).to eq(:merge_request)
      expect(described_class.event_type_from_id(7)).to eq(:work_item)
      expect(described_class.event_type_from_id(9)).to eq(:scheduled)
    end

    it 'returns nil for an unknown id' do
      expect(described_class.event_type_from_id(99)).to be_nil
    end
  end

  describe 'scopes' do
    describe '.active' do
      it 'returns only active triggers' do
        active_trigger = create(:ai_flow_trigger, project: project)
        create(:ai_flow_trigger, :inactive, project: project)

        expect(described_class.active).to contain_exactly(active_trigger)
      end
    end

    describe '.factory_managed and .not_factory_managed' do
      it 'splits the triggers on whether a factory stage is set' do
        managed = create(:ai_flow_trigger, project: project, factory_stage: :build)
        unmanaged = create(:ai_flow_trigger, project: project)

        expect(described_class.factory_managed).to contain_exactly(managed)
        expect(described_class.not_factory_managed).to contain_exactly(unmanaged)
      end
    end

    describe '.with_catalog_item_consumer' do
      it 'returns only the triggers backed by a catalog item consumer' do
        catalog = create(:ai_flow_trigger, :for_catalog_consumer, project: project)
        create(:ai_flow_trigger, project: project)

        expect(described_class.with_catalog_item_consumer).to contain_exactly(catalog)
      end
    end

    describe '.with_description' do
      it 'returns only the triggers with an exactly matching description' do
        trigger = create(:ai_flow_trigger, project: project, description: 'Software Factory: build')
        create(:ai_flow_trigger, project: project, description: 'Software Factory: build loop')

        expect(described_class.with_description('Software Factory: build')).to contain_exactly(trigger)
      end
    end

    describe '.with_ids' do
      it 'filters triggers by id' do
        triggers = create_list(:ai_flow_trigger, 3, project: project)

        expect(project.ai_flow_triggers.with_ids([triggers[0].id, triggers[1].id])).to contain_exactly(
          triggers[0], triggers[1]
        )
      end
    end

    describe '.by_item_consumer_ids' do
      let_it_be(:item_consumer1) { create(:ai_catalog_item_consumer, :child_item_consumer, :for_flow, project:) }
      let_it_be(:item_consumer2) { create(:ai_catalog_item_consumer, :child_item_consumer, :for_flow, project:) }
      let_it_be(:item_consumer3) { create(:ai_catalog_item_consumer, :child_item_consumer, :for_flow, project:) }

      let_it_be(:trigger1) do
        create(:ai_flow_trigger, :for_catalog_consumer, project: project, ai_catalog_item_consumer: item_consumer1)
      end

      let_it_be(:trigger2) do
        create(:ai_flow_trigger, :for_catalog_consumer, project: project, ai_catalog_item_consumer: item_consumer2)
      end

      let_it_be(:trigger3) do
        create(:ai_flow_trigger, :for_catalog_consumer, project: project, ai_catalog_item_consumer: item_consumer3)
      end

      let_it_be(:trigger_not_for_consumer) do
        create(:ai_flow_trigger, project: project, ai_catalog_item_consumer: nil, config_path: 'bla')
      end

      it 'returns triggers filtered by item_consumer_ids' do
        expect(described_class.by_item_consumer_ids([item_consumer1.id, item_consumer2.id]))
          .to contain_exactly(trigger1, trigger2)

        expect(described_class.by_item_consumer_ids([item_consumer1.id])).to contain_exactly(trigger1)
        expect(described_class.by_item_consumer_ids([])).to be_empty
        expect(described_class.by_item_consumer_ids(nil)).to contain_exactly(trigger_not_for_consumer)
      end
    end

    describe '.preload_item_consumer' do
      it 'preloads the item consumer' do
        create(:ai_flow_trigger, :for_catalog_consumer, project: project)

        trigger = described_class.preload_item_consumer.first

        expect(trigger.association(:ai_catalog_item_consumer)).to be_loaded
      end
    end

    describe '.ordered_by_id' do
      let_it_be(:consumer) { create(:ai_catalog_item_consumer, :child_item_consumer, :for_flow, project:) }
      let_it_be(:first) do
        create(:ai_flow_trigger, :for_catalog_consumer, project: project, ai_catalog_item_consumer: consumer)
      end

      let_it_be(:second) do
        create(:ai_flow_trigger, :for_catalog_consumer, project: project, ai_catalog_item_consumer: consumer,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]])
      end

      it 'returns triggers ordered by id ascending' do
        expect(described_class.by_item_consumer_ids([consumer.id]).ordered_by_id).to eq([first, second])
      end
    end

    describe '.by_service_accounts' do
      subject(:by_service_accounts) do
        described_class.by_service_accounts(
          [
            trigger_for_consumer_with_included_service_account.service_account,
            trigger_for_included_service_account.user
          ]
        )
      end

      let_it_be(:trigger_for_included_service_account) do
        create(:ai_flow_trigger, project: project)
      end

      let_it_be(:trigger_for_excluded_service_account) do
        create(:ai_flow_trigger, project: project)
      end

      let_it_be(:trigger_for_consumer_with_included_service_account) do
        create(:ai_flow_trigger, :for_catalog_consumer, project: project)
      end

      let_it_be(:trigger_for_consumer_with_excluded_service_account) do
        create(:ai_flow_trigger, :for_catalog_consumer, project: project)
      end

      it 'returns the triggers filtered by service_account' do
        expect(by_service_accounts).to contain_exactly(
          trigger_for_included_service_account, trigger_for_consumer_with_included_service_account
        )
      end

      it 'does not use a subquery' do
        expect(by_service_accounts.to_sql).not_to include('IN (SELECT "users"."id" FROM "users"')
      end

      context 'with an autonomous trigger holding a dedicated account' do
        let_it_be(:autonomous_account) { create(:service_account, composite_identity_enforced: false) }
        let!(:autonomous_trigger) do
          create(:ai_flow_trigger, :for_catalog_consumer, project: project,
            event_types: [described_class::EVENT_TYPES[:scheduled]],
            autonomous_service_account: autonomous_account)
        end

        it 'leaves it out, because the account answers no interactive event' do
          expect(described_class.by_service_accounts([autonomous_account])).to be_empty
        end
      end

      context 'when querying for nil as well' do
        subject(:by_service_accounts) do
          described_class.by_service_accounts(
            [
              trigger_for_consumer_with_included_service_account.service_account,
              nil
            ]
          )
        end

        it 'filters out the nils' do
          expect(by_service_accounts).to contain_exactly(trigger_for_consumer_with_included_service_account)
        end
      end

      context 'when passing in a relation' do
        subject(:by_service_accounts) do
          described_class.by_service_accounts(
            User.where(id: [trigger_for_consumer_with_included_service_account.service_account.id])
          )
        end

        it 'uses a subquery to get the results' do
          expect(by_service_accounts.to_sql).to include('IN (SELECT "users"."id" FROM "users"')
          expect(by_service_accounts).to contain_exactly(trigger_for_consumer_with_included_service_account)
        end
      end

      context 'with an inheritance consumer trigger' do
        let_it_be(:group) { create(:group) }
        let_it_be(:inheritance_consumer) { create(:ai_catalog_item_consumer, :inheritance, group: group) }
        let_it_be(:inheritance_trigger) do
          create(:ai_flow_trigger, :for_inheritance_consumer, group: group,
            ai_catalog_item_consumer: inheritance_consumer)
        end

        it 'does not return inheritance triggers because the SA is on the consumer itself, not user_id or parent' do
          service_account = inheritance_consumer.service_account

          expect(described_class.by_service_accounts([service_account])).not_to include(inheritance_trigger)
        end
      end
    end

    describe '.include_parent_item_consumer' do
      let_it_be(:trigger) { create(:ai_flow_trigger, :for_catalog_consumer, project: project) }

      it 'preloads the association' do
        loaded_trigger = described_class.where(id: [trigger.id]).include_parent_item_consumer.first

        expect(loaded_trigger.association(:parent_item_consumer)).to be_loaded
      end
    end
  end

  describe '.triggered_on' do
    before do
      stub_const("#{described_class}::EVENT_TYPES", {
        mention: 0,
        comment: 1,
        issue_created: 2
      })
    end

    context 'when filtering by mention event type' do
      let_it_be(:mention_trigger) do
        create(:ai_flow_trigger,
          project: project,
          user: user,
          event_types: [0],
          description: 'Mention trigger')
      end

      let_it_be(:multiple_types_trigger) do
        create(:ai_flow_trigger,
          project: project,
          user: user,
          event_types: [0, 1],
          description: 'Multiple types trigger')
      end

      let_it_be(:other_type_trigger) do
        create(:ai_flow_trigger,
          project: project,
          user: user,
          event_types: [1, 2],
          description: 'Other type trigger')
      end

      it 'returns triggers that contain the mention event type' do
        result = described_class.triggered_on(:mention)

        expect(result).to contain_exactly(mention_trigger, multiple_types_trigger)
      end

      it 'returns triggers that contain the comment event type' do
        result = described_class.triggered_on(:comment)

        expect(result).to contain_exactly(multiple_types_trigger, other_type_trigger)
      end
    end
  end

  describe '.with_last_run_status' do
    before do
      create(:ai_flow_trigger, project: project, user: user)
    end

    where(:status) { %i[failed skipped] }

    with_them do
      it 'sends one query' do
        triggers = project.reload.ai_flow_triggers.with_last_run(::Ai::DuoWorkflows::Workflow.all)

        recorder = ActiveRecord::QueryRecorder.new { triggers.with_last_run_status(status).to_a }

        expect(recorder.count).to eq(1)
      end
    end
  end

  describe '.for_autonomous_service_account' do
    let_it_be(:account) { create(:service_account, composite_identity_enforced: false) }
    let_it_be(:other_project) { create(:project, :in_group) }

    let!(:trigger) do
      create(:ai_flow_trigger, :autonomous, project: project, autonomous_service_account: account)
    end

    it 'returns the triggers backed by the account in the project' do
      expect(described_class.for_autonomous_service_account(account, project)).to contain_exactly(trigger)
    end

    it 'ignores a trigger backed by a different account' do
      create(:ai_flow_trigger, :autonomous, project: project)

      expect(described_class.for_autonomous_service_account(account, project)).to contain_exactly(trigger)
    end

    # Entitlement must not carry across projects, so the same account in another
    # project is not a match.
    it 'ignores the same account in another project' do
      create(:ai_flow_trigger, :autonomous, project: other_project, autonomous_service_account: account)

      expect(described_class.for_autonomous_service_account(account, other_project))
        .not_to include(trigger)
      expect(described_class.for_autonomous_service_account(account, project)).to contain_exactly(trigger)
    end

    it 'returns nil when the service account is missing' do
      expect(described_class.for_autonomous_service_account(nil, project)).to be_empty
    end

    it 'returns nil when the project is missing' do
      expect(described_class.for_autonomous_service_account(account, nil)).to be_empty
    end
  end

  describe 'autonomous trigger validations' do
    let_it_be(:autonomous_account) { create(:service_account, composite_identity_enforced: false) }

    let(:unsupported_target_message) do
      s_('AICatalog|Scheduled automations are not supported for this flow')
    end

    def autonomous_trigger(**attrs)
      build(:ai_flow_trigger, :for_catalog_consumer,
        event_types: [described_class::EVENT_TYPES[:scheduled]],
        autonomous_service_account: autonomous_account, **attrs)
    end

    it 'accepts an autonomous trigger with a non-composite account' do
      expect(autonomous_trigger).to be_valid
    end

    it 'rejects an autonomous trigger whose account enforces composite identity' do
      trigger = autonomous_trigger(
        autonomous_service_account: create(:service_account, composite_identity_enforced: true)
      )

      expect(trigger).to be_invalid
      expect(trigger.errors[:base])
        .to include(
          s_('AICatalog|The service account for this automation must not have composite identity enforced')
        )
    end

    it 'rejects a catalog autonomous trigger with no account of its own' do
      trigger = autonomous_trigger(autonomous_service_account: nil)

      expect(trigger).to be_invalid
      expect(trigger.errors[:autonomous_service_account]).to include("can't be blank")
    end

    it 'rejects mixing autonomous and interactive event types' do
      trigger = autonomous_trigger(
        event_types: [described_class::EVENT_TYPES[:scheduled], described_class::EVENT_TYPES[:mention]]
      )

      expect(trigger).to be_invalid
      expect(trigger.errors[:event_types].join)
        .to include(format(s_('AICatalog|cannot combine autonomous event types (%{event_types}) with ' \
          'other event types. Create a separate automation for them.'), event_types: 'scheduled'))
    end

    it 'rejects an autonomous service account on a non-autonomous trigger' do
      trigger = autonomous_trigger(event_types: [described_class::EVENT_TYPES[:mention]])

      expect(trigger).to be_invalid
      expect(trigger.errors[:autonomous_service_account]).to include('must be blank')
    end

    it 'reports only the missing event types when they are blank' do
      trigger = autonomous_trigger(event_types: [])

      expect(trigger).to be_invalid
      expect(trigger.errors[:event_types]).to include("can't be blank")
      expect(trigger.errors[:autonomous_service_account]).to be_empty
    end

    it 'rejects a composite account set by id, without the association loaded' do
      account = create(:service_account, composite_identity_enforced: true)
      trigger = build(:ai_flow_trigger, :for_catalog_consumer,
        event_types: [described_class::EVENT_TYPES[:scheduled]],
        autonomous_service_account_id: account.id)

      expect(trigger.association(:autonomous_service_account)).not_to be_loaded
      expect(trigger).to be_invalid
      expect(trigger.errors[:base])
        .to include(
          s_('AICatalog|The service account for this automation must not have composite identity enforced')
        )
    end

    context 'with the security_policy event type' do
      let_it_be(:bl_item) do
        create(:ai_catalog_flow, :public,
          foundational_flow_reference: ::Ai::Catalog::FoundationalFlow::BL_SECURITY_FLOW_REFERENCE)
      end

      let(:security_policy) { described_class::EVENT_TYPES[:security_policy] }

      def policy_trigger(item, event_types: [security_policy])
        build_consumer_trigger(item, :autonomous).tap { |trigger| trigger.event_types = event_types }
      end

      it 'is autonomous' do
        expect(policy_trigger(bl_item)).to be_autonomous_only
      end

      it 'accepts it on a foundational flow that supports it, with no schedule' do
        trigger = policy_trigger(bl_item)

        expect(trigger).to be_valid
        expect(trigger.filter.to_h).not_to have_key('scheduled')
      end

      # Only a cron schedule needs a schedulable flow.
      it 'accepts it on a flow that cannot run on a schedule' do
        trigger = policy_trigger(bl_item)
        allow(trigger).to receive(:schedulable_target?).and_return(false)

        expect(trigger).to be_valid
      end

      it 'refuses the scheduled event type on a flow that cannot run on a schedule' do
        trigger = build_consumer_trigger(foundational_item, :autonomous)
        allow(trigger).to receive(:schedulable_target?).and_return(false)

        expect(trigger).to be_invalid
        expect(trigger.errors[:base]).to include(unsupported_target_message)
      end

      it 'refuses it on a foundational flow that does not support it' do
        trigger = policy_trigger(foundational_item)

        expect(trigger).to be_invalid
        expect(trigger.errors[:event_types])
          .to include(s_('AICatalog|include some types that this flow does not support'))
      end

      it 'refuses it on a custom flow, which has no supported events list' do
        trigger = policy_trigger(custom_item)

        expect(trigger).to be_invalid
        expect(trigger.errors[:event_types])
          .to include(s_('AICatalog|include some types that this flow does not support'))
      end

      it 'refuses mixing it with other event types' do
        trigger = policy_trigger(bl_item,
          event_types: [security_policy, described_class::EVENT_TYPES[:pipeline_hooks]])

        expect(trigger).to be_invalid
        expect(trigger.errors[:event_types].join)
          .to include('cannot combine autonomous event types (security_policy) with other event types')
      end
    end

    context 'with a config_path trigger, which would run as a caller-supplied user' do
      def config_path_trigger(composite:)
        build(:ai_flow_trigger,
          event_types: [described_class::EVENT_TYPES[:scheduled]],
          user: create(:service_account, composite_identity_enforced: composite))
      end

      it 'refuses the autonomous event type regardless of composite identity' do
        [true, false].each do |composite|
          trigger = config_path_trigger(composite: composite)

          expect(trigger).to be_invalid
          expect(trigger.errors[:base]).to include(unsupported_target_message)
        end
      end

      it 'still accepts interactive event types' do
        trigger = build(:ai_flow_trigger,
          event_types: [described_class::EVENT_TYPES[:mention]],
          user: create(:service_account, composite_identity_enforced: false))

        expect(trigger).to be_valid
      end
    end

    context 'with an external agent, which runs a third-party CLI' do
      def external_agent_trigger(item, **attrs)
        build(:ai_flow_trigger, :for_catalog_consumer,
          project: project,
          event_types: [described_class::EVENT_TYPES[:scheduled]],
          autonomous_service_account: autonomous_account,
          ai_catalog_item_consumer: create(:ai_catalog_item_consumer, :child_item_consumer,
            project: project, item: item),
          **attrs)
      end

      it 'refuses the autonomous event type whether or not GitLab maintains the agent' do
        [external_agent_item, maintained_external_agent_item].each do |item|
          trigger = external_agent_trigger(item)

          expect(trigger).to be_invalid
          expect(trigger.errors[:base]).to include(unsupported_target_message)
        end
      end

      it 'still accepts interactive event types' do
        trigger = external_agent_trigger(external_agent_item,
          event_types: [described_class::EVENT_TYPES[:mention]],
          autonomous_service_account: nil)

        expect(trigger).to be_valid
      end

      it 'refuses repointing an existing scheduled trigger at an external agent' do
        trigger = create(:ai_flow_trigger, :autonomous, project: project)

        trigger.ai_catalog_item_consumer = create(:ai_catalog_item_consumer, :child_item_consumer,
          project: project, item: external_agent_item)

        expect(trigger).to be_invalid
        expect(trigger.errors[:base]).to include(unsupported_target_message)
      end

      it 'still allows deactivating a row that already holds the combination' do
        trigger = external_agent_trigger(external_agent_item)
        trigger.save!(validate: false)

        expect(trigger.update(active: false)).to be(true)
      end
    end

    it 'accepts the autonomous event type on a custom catalog flow' do
      expect(build_consumer_trigger(custom_item, :autonomous)).to be_valid
    end

    it 'accepts the autonomous event type on a foundational flow that opts in' do
      developer_item = create(:ai_catalog_flow, :public, foundational_flow_reference: 'developer/v1')

      expect(build_consumer_trigger(developer_item, :autonomous)).to be_valid
    end

    it 'refuses the autonomous event type on a foundational flow that does not opt in' do
      trigger = build_consumer_trigger(foundational_item, :autonomous)

      expect(trigger).to be_invalid
      expect(trigger.errors[:base]).to include(unsupported_target_message)
    end
  end

  describe '#container' do
    context 'when project is set' do
      let(:flow_trigger) { build(:ai_flow_trigger, project: project) }

      it 'returns the project' do
        expect(flow_trigger.container).to eq(project)
      end
    end

    context 'when group is set' do
      let(:flow_trigger) { build(:ai_flow_trigger, :for_inheritance_consumer) }

      it 'returns the group' do
        expect(flow_trigger.container).to eq(flow_trigger.group)
      end
    end
  end

  describe '#authorization_subject' do
    let(:scoped_project) { build_stubbed(:project) }

    context 'with a group trigger' do
      let(:flow_trigger) { build_stubbed(:ai_flow_trigger, :for_inheritance_consumer) }

      it 'returns the trigger scoped to the project' do
        expect(flow_trigger.authorization_subject(project: scoped_project))
          .to be_a(Ai::FlowTriggerAuthorizationSubject)
          .and have_attributes(flow_trigger: flow_trigger, project: scoped_project)
      end

      it 'returns itself when given nil' do
        expect(flow_trigger.authorization_subject(project: nil)).to eq(flow_trigger)
      end
    end

    context 'with a project trigger' do
      let(:flow_trigger) { build_stubbed(:ai_flow_trigger) }

      it 'returns itself' do
        expect(flow_trigger.authorization_subject(project: scoped_project)).to eq(flow_trigger)
      end
    end
  end

  describe '#service_account' do
    subject(:service_account) { flow_trigger.service_account }

    context 'when user is set' do
      let(:flow_trigger) { build(:ai_flow_trigger) }

      it { is_expected.to eq(flow_trigger.user).and(be_a_kind_of(User)) }
    end

    context 'when ai_catalog_item_consumer is set' do
      let(:flow_trigger) { build(:ai_flow_trigger, :for_catalog_consumer, project: project) }

      it { is_expected.to eq(flow_trigger.ai_catalog_item_consumer.active_service_account).and(be_a_kind_of(User)) }
    end

    # This case shouldn't happen. The code is written in a way to return nil,
    # so that we don't silently fall back to the user association.
    context 'when ai_catalog_item_consumer and user are set, but there is no active service account' do
      let(:ai_catalog_item_consumer) { build(:ai_catalog_item_consumer) }
      let(:user) { build(:user) }

      let(:flow_trigger) { build(:ai_flow_trigger, user:, project:, ai_catalog_item_consumer:) }

      it { is_expected.to be_nil }
    end

    context 'when the trigger has its own autonomous service account' do
      let(:autonomous_service_account) { build(:service_account) }

      let(:flow_trigger) do
        build(:ai_flow_trigger, :for_catalog_consumer,
          event_types: [Ai::FlowTrigger::EVENT_TYPES[:scheduled]],
          autonomous_service_account: autonomous_service_account)
      end

      it { is_expected.to eq(autonomous_service_account) }
    end

    context 'when ai_catalog_item_consumer has no parent_item_consumer' do
      let_it_be(:consumer_with_no_parent) do
        create(:ai_catalog_item_consumer, :for_flow, project: project, parent_item_consumer: nil)
      end

      let_it_be(:flow_trigger) do
        build(
          :ai_flow_trigger, :for_catalog_consumer,
          project: project, ai_catalog_item_consumer: consumer_with_no_parent
        )
      end

      it { is_expected.to be_nil }
    end
  end

  describe '#service_account_id' do
    subject(:service_account_id) { flow_trigger.service_account_id }

    context 'when user is set' do
      let(:flow_trigger) { create(:ai_flow_trigger) }

      it { is_expected.to eq(flow_trigger.user_id).and(be_an(Integer)) }
    end

    context 'when ai_catalog_item_consumer is set' do
      let(:flow_trigger) { create(:ai_flow_trigger, :for_catalog_consumer) }

      it { is_expected.to eq(flow_trigger.parent_item_consumer.service_account_id).and(be_an(Integer)) }
    end

    context 'when ai_catalog_item_consumer and user are set, but there is no active service account' do
      let(:ai_catalog_item_consumer) { build(:ai_catalog_item_consumer) }
      let(:user) { build(:user) }

      let(:flow_trigger) { build(:ai_flow_trigger, user:, project:, ai_catalog_item_consumer:) }

      it { is_expected.to be_nil }
    end

    context 'when the trigger has its own autonomous service account' do
      let(:autonomous_service_account) { create(:service_account) }

      let(:flow_trigger) do
        build(:ai_flow_trigger, :for_catalog_consumer,
          event_types: [described_class::EVENT_TYPES[:scheduled]],
          autonomous_service_account: autonomous_service_account)
      end

      it 'wins over the consumer shared account' do
        expect(service_account_id).to eq(autonomous_service_account.id)
        expect(service_account_id).not_to eq(flow_trigger.parent_item_consumer&.service_account_id)
      end
    end

    context 'when ai_catalog_item_consumer has no parent_item_consumer' do
      let_it_be(:consumer_with_no_parent) do
        create(:ai_catalog_item_consumer, :for_flow, project: project, parent_item_consumer: nil)
      end

      let_it_be(:flow_trigger) do
        build(
          :ai_flow_trigger, :for_catalog_consumer,
          project: project, ai_catalog_item_consumer: consumer_with_no_parent
        )
      end

      it { is_expected.to be_nil }
    end

    context 'when ai_catalog_item_consumer_id references a record that no longer exists' do
      let(:flow_trigger) do
        build(:ai_flow_trigger, project: project, ai_catalog_item_consumer_id: non_existing_record_id)
      end

      it { is_expected.to be_nil }
    end

    context 'when ai_catalog_item_consumer is an inheritance consumer with its own service account' do
      let(:flow_trigger) { create(:ai_flow_trigger, :for_inheritance_consumer) }

      it { is_expected.to eq(flow_trigger.ai_catalog_item_consumer.service_account_id).and(be_an(Integer)) }
    end
  end

  describe '#autonomous_only?' do
    using RSpec::Parameterized::TableSyntax

    where(:event_types, :autonomous_only) do
      [Ai::FlowTrigger::EVENT_TYPES[:scheduled]]                                         | true
      [Ai::FlowTrigger::EVENT_TYPES[:security_policy]]                                   | true
      [Ai::FlowTrigger::EVENT_TYPES[:scheduled], Ai::FlowTrigger::EVENT_TYPES[:mention]] | false
      [Ai::FlowTrigger::EVENT_TYPES[:mention]]                                           | false
      []                                                                                 | false
      nil                                                                                | false
    end

    with_them do
      it 'returns true only when all event types are autonomous' do
        flow_trigger = build(:ai_flow_trigger, project: project, event_types: event_types)

        expect(flow_trigger.autonomous_only?).to eq(autonomous_only)
      end
    end
  end

  describe '#scheduled?' do
    using RSpec::Parameterized::TableSyntax

    where(:event_types, :scheduled) do
      [Ai::FlowTrigger::EVENT_TYPES[:scheduled]]                                         | true
      [Ai::FlowTrigger::EVENT_TYPES[:scheduled], Ai::FlowTrigger::EVENT_TYPES[:mention]] | true
      [Ai::FlowTrigger::EVENT_TYPES[:mention]]                                           | false
      []                                                                                 | false
      nil                                                                                | false
    end

    with_them do
      it 'returns true when the scheduled event type is present' do
        flow_trigger = build(:ai_flow_trigger, project: project, event_types: event_types)

        expect(flow_trigger.scheduled?).to eq(scheduled)
      end
    end
  end

  describe '#includes_autonomous?' do
    using RSpec::Parameterized::TableSyntax

    where(:event_types, :includes_autonomous) do
      [Ai::FlowTrigger::EVENT_TYPES[:scheduled]]                                         | true
      [Ai::FlowTrigger::EVENT_TYPES[:security_policy]]                                   | true
      [Ai::FlowTrigger::EVENT_TYPES[:scheduled], Ai::FlowTrigger::EVENT_TYPES[:mention]] | true
      [Ai::FlowTrigger::EVENT_TYPES[:mention]]                                           | false
      []                                                                                 | false
      nil                                                                                | false
    end

    with_them do
      it 'returns true when any event type is autonomous' do
        flow_trigger = build(:ai_flow_trigger, project: project, event_types: event_types)

        expect(flow_trigger.includes_autonomous?).to eq(includes_autonomous)
      end
    end
  end
end
