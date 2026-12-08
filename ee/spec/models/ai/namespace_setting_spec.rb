# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::NamespaceSetting, feature_category: :ai_abstraction_layer do
  describe 'concerns' do
    it { is_expected.to include_module(Ai::HasRolePermissions) }

    it_behaves_like 'settings with role permissions'
  end

  describe 'database' do
    it 'uses the correct table name' do
      expect(described_class.table_name).to eq('namespace_ai_settings')
    end
  end

  describe 'associations' do
    it { is_expected.to belong_to(:namespace).inverse_of(:ai_settings) }
    it { is_expected.to belong_to(:external_agent_service_account).class_name('User').optional }
  end

  describe 'seen foundational references' do
    let(:setting) { build(:namespace_ai_settings) }

    it 'has none by default' do
      expect(setting.seen_foundational_flow_references).to eq([])
      expect(setting.seen_foundational_agent_references).to eq([])
    end

    it 'stores the references in feature_settings' do
      setting.seen_foundational_flow_references = %w[code_review/v1]
      setting.seen_foundational_agent_references = %w[duo_planner]

      expect(setting).to be_valid
      expect(setting.feature_settings).to include(
        'seen_foundational_flow_references' => %w[code_review/v1],
        'seen_foundational_agent_references' => %w[duo_planner]
      )
    end
  end

  describe 'validations' do
    it { is_expected.to validate_inclusion_of(:duo_workflow_mcp_enabled).in_array([true, false]) }
    it { is_expected.to validate_inclusion_of(:ai_usage_data_collection_enabled).in_array([true, false]) }
    it { is_expected.to validate_presence_of(:prompt_injection_protection_level) }
    it { is_expected.to validate_inclusion_of(:ai_catalog_restricted_to_group_hierarchy).in_array([true, false]) }
    it { is_expected.to validate_inclusion_of(:web_search_enabled).in_array([true, false]) }
    it { is_expected.to validate_inclusion_of(:external_agent_audit_event_content_enabled).in_array([true, false]) }
    it { is_expected.to validate_inclusion_of(:duo_workflow_file_attachments_enabled).in_array([true, false]) }

    describe 'duo_workflow_file_attachments_enabled default' do
      it 'is true for a new record' do
        expect(described_class.new.duo_workflow_file_attachments_enabled).to be(true)
      end

      it 'writes true on insert' do
        setting = create(:group).ai_settings.tap(&:save!)

        expect(setting.reload.duo_workflow_file_attachments_enabled).to be(true)
      end
    end

    describe 'auto_model_routing_enabled' do
      let(:setting) { create(:group).ai_settings.tap(&:save!) }

      it 'is nil by default' do
        expect(setting.auto_model_routing_enabled).to be_nil
      end

      it 'is valid when an unrelated attribute changes while unset' do
        setting.duo_workflow_mcp_enabled = true

        expect(setting).to be_valid
      end

      it 'accepts only boolean values once set' do
        setting.update!(auto_model_routing_enabled: true)
        expect(setting).to be_valid

        setting.update!(auto_model_routing_enabled: false)
        expect(setting).to be_valid

        setting.auto_model_routing_enabled = nil
        expect(setting).to be_invalid
      end
    end

    it_behaves_like 'settings with domain list limits' do
      let_it_be(:namespace) { create(:group) }
      let(:setting) { create(:namespace_ai_settings, namespace: namespace) }
    end

    describe 'configured_at' do
      let(:setting) { build(:namespace_ai_settings, configured_at: configured_at) }

      context 'when empty' do
        let(:configured_at) { {} }

        it { expect(setting).to be_valid }
      end

      context 'when every tracked setting has a timestamp' do
        let(:configured_at) do
          described_class::PROVENANCE_TRACKED_SETTINGS.index_with('2026-09-14T10:00:00Z')
        end

        it { expect(setting).to be_valid }
      end

      # The schema accepts this key a release before anything stamps it, so nodes still on the
      # previous release can save rows that newer nodes stamped. Remove this context when
      # https://gitlab.com/gitlab-org/gitlab/-/work_items/640866 adds it to PROVENANCE_TRACKED_SETTINGS.
      context 'when external_agent_audit_event_content_enabled has a timestamp' do
        let(:configured_at) { { 'external_agent_audit_event_content_enabled' => '2026-09-14T10:00:00Z' } }

        it { expect(setting).to be_valid }
      end

      context 'when a key is not a tracked setting' do
        let(:configured_at) { { 'duo_agent_platform_enabled' => '2026-09-14T10:00:00Z' } }

        it 'is invalid' do
          expect(setting).not_to be_valid
          expect(setting.errors[:configured_at]).to be_present
        end
      end

      context 'when a value is not a date-time' do
        let(:configured_at) { { 'duo_workflow_mcp_enabled' => 'yesterday' } }

        it 'is invalid' do
          expect(setting).not_to be_valid
          expect(setting.errors[:configured_at]).to be_present
        end
      end
    end

    describe 'feature_settings' do
      let(:setting) { build(:namespace_ai_settings, feature_settings: feature_settings) }

      context 'with seen foundational flow and agent references' do
        let(:feature_settings) do
          {
            'seen_foundational_flow_references' => %w[code_review/v1],
            'seen_foundational_agent_references' => %w[duo_planner]
          }
        end

        it { expect(setting).to be_valid }
      end

      context 'when a seen reference is not a string' do
        let(:feature_settings) { { 'seen_foundational_flow_references' => [1] } }

        it 'is invalid' do
          expect(setting).not_to be_valid
          expect(setting.errors[:feature_settings]).to be_present
        end
      end
    end

    describe '#validate_top_level_group_settings' do
      where(:setting) do
        %w[
          ai_catalog_restricted_to_group_hierarchy web_search_enabled duo_workflow_file_attachments_enabled
          external_agent_audit_event_content_enabled auto_model_routing_enabled
        ]
      end

      with_them do
        context 'when namespace is a root group' do
          let(:ai_settings) { create(:group).ai_settings }

          it 'is valid when the setting is changed' do
            ai_settings.public_send(:"#{setting}=", !ai_settings.public_send(setting))

            expect(ai_settings).to be_valid
          end
        end

        context 'when namespace is a sub-group' do
          let(:ai_settings) { create(:group, parent: create(:group)).ai_settings }

          it 'is invalid when the setting is changed' do
            ai_settings.public_send(:"#{setting}=", !ai_settings.public_send(setting))

            expect(ai_settings).not_to be_valid
            expect(ai_settings.errors[setting]).to include('can only be set for top-level groups')
          end
        end

        context 'when namespace is a personal namespace' do
          let(:ai_settings) { described_class.new(namespace: create(:namespace)) }

          it 'is invalid when the setting is changed' do
            ai_settings.public_send(:"#{setting}=", !ai_settings.public_send(setting))

            expect(ai_settings).not_to be_valid
            expect(ai_settings.errors[setting]).to include('can only be set for top-level groups')
          end
        end
      end

      context 'when no top-level-only setting changes on a sub-group' do
        let(:ai_settings) { create(:group, parent: create(:group)).ai_settings }

        it 'is valid when the record is created' do
          expect(ai_settings).to be_valid
        end

        it 'is valid when an unrelated attribute changes' do
          ai_settings.save!

          ai_settings.duo_workflow_mcp_enabled = true

          expect(ai_settings).to be_valid
        end
      end

      context 'when a process still caches the old file attachments column default' do
        around do |example|
          set_file_attachments_column_default(false)
          example.run
        ensure
          set_file_attachments_column_default(true)
        end

        let(:subgroup) { create(:group, parent: create(:group)) }

        it 'saves a sub-group whose new settings row keeps the default' do
          expect(subgroup.ai_settings.changed).to include('duo_workflow_file_attachments_enabled')

          expect(subgroup.update(description: 'x')).to be(true)
          expect(subgroup.ai_settings.reload.duo_workflow_file_attachments_enabled).to be(true)
        end

        it 'rejects a sub-group turning file attachments off' do
          subgroup.ai_settings.duo_workflow_file_attachments_enabled = false

          expect(subgroup.ai_settings).not_to be_valid
        end

        def set_file_attachments_column_default(value)
          described_class.connection.change_column_default(
            described_class.table_name, :duo_workflow_file_attachments_enabled, value
          )
          described_class.reset_column_information
        end
      end

      it 'reports every top-level-only setting changed on a sub-group' do
        ai_settings = create(:group, parent: create(:group)).ai_settings
        ai_settings.web_search_enabled = true
        ai_settings.duo_workflow_file_attachments_enabled = false

        expect(ai_settings).not_to be_valid
        expect(ai_settings.errors.attribute_names)
          .to contain_exactly(:web_search_enabled, :duo_workflow_file_attachments_enabled)
      end
    end
  end

  describe 'external agent service account validations' do
    let_it_be_with_reload(:group) { create(:group) }
    let_it_be_with_reload(:account) do
      create(:service_account, composite_identity_enforced: true, provisioned_by_group: group)
    end

    let(:ai_settings) { group.ai_settings }
    let(:used_by_flow_message) do
      'must not be used by an AI Catalog flow, flow trigger or GitLab Duo Agent Platform workflow'
    end

    def errors_for(settings, user)
      settings.external_agent_service_account = user
      settings.validate
      settings.errors[:external_agent_service_account_id]
    end

    it 'accepts an active composite service account provisioned by the root group' do
      expect(errors_for(ai_settings, account)).to be_empty
    end

    it 'is valid when unset' do
      expect(errors_for(ai_settings, nil)).to be_empty
    end

    context 'when the namespace is a subgroup' do
      let(:subgroup) { create(:group, parent: group) }

      it 'is invalid' do
        expect(errors_for(subgroup.ai_settings, account)).to include('can only be set for top-level groups')
      end
    end

    context 'when the namespace is a personal namespace' do
      it 'is invalid' do
        expect(errors_for(described_class.new(namespace: create(:namespace)), account))
          .to include('can only be set for top-level groups')
      end
    end

    it 'is invalid for an account that does not exist' do
      ai_settings.external_agent_service_account_id = non_existing_record_id
      ai_settings.validate

      expect(ai_settings.errors[:external_agent_service_account_id])
        .to include('must be a service account with composite identity enabled')
    end

    it 'is invalid for a human user' do
      expect(errors_for(ai_settings, create(:user)))
        .to include('must be a service account with composite identity enabled')
    end

    it 'is invalid for a service account without composite identity' do
      account.update!(composite_identity_enforced: false)

      expect(errors_for(ai_settings, account)).to include('must be a service account with composite identity enabled')
    end

    it 'is invalid for a blocked service account' do
      account.block!

      expect(errors_for(ai_settings, account)).to include('must be active')
    end

    it 'is invalid for a service account provisioned by another group' do
      other = create(:service_account, composite_identity_enforced: true, provisioned_by_group: create(:group))

      expect(errors_for(ai_settings, other)).to include('must be provisioned by this group')
    end

    it 'is invalid for a service account an AI Catalog flow acts as' do
      create(:ai_catalog_item_consumer, :for_flow, group: group, project: nil, service_account: account)

      expect(errors_for(ai_settings, account)).to include(used_by_flow_message)
    end

    it 'is invalid for a service account a flow trigger acts as' do
      create(:ai_flow_trigger, project: create(:project, group: group), user: account)

      expect(errors_for(ai_settings, account)).to include(used_by_flow_message)
    end

    it 'is invalid for a service account that ran a Duo Agent Platform workflow' do
      create(:duo_workflows_workflow, project: create(:project, group: group), service_account: account)

      expect(errors_for(ai_settings, account)).to include(used_by_flow_message)
    end

    context 'when unset on a subgroup that holds a stored value' do
      let(:subgroup) { create(:group, parent: group) }

      it 'is valid' do
        settings = subgroup.ai_settings || subgroup.build_ai_settings
        settings.save! unless settings.persisted?
        settings.update_column(:external_agent_service_account_id, account.id)

        expect(errors_for(settings.reload, nil)).to be_empty
      end
    end

    it 'does not re-validate a stored account when another attribute changes' do
      ai_settings.update!(external_agent_service_account: account)
      account.block!

      ai_settings.reload.duo_workflow_mcp_enabled = true

      expect(ai_settings).to be_valid
    end
  end

  describe 'web_search_denied_domains' do
    let_it_be(:group) { create(:group) }

    it_behaves_like 'settings with a web search denylist' do
      let(:setting) { group.ai_settings }
    end

    context 'when namespace is a sub-group' do
      let(:subgroup) { create(:group, parent: group) }
      let(:ai_settings) { subgroup.ai_settings }

      it 'is invalid when the list is changed' do
        ai_settings.web_search_denied_domains = ['example.com']

        expect(ai_settings).not_to be_valid
        expect(ai_settings.errors[:web_search_denied_domains]).to include('can only be set for top-level groups')
      end
    end
  end

  describe 'enums' do
    it 'defines prompt injection protection level enum' do
      is_expected.to define_enum_for(:prompt_injection_protection_level).with_values(log_only: 0, no_checks: 1,
        interrupt: 2)
    end
  end

  describe 'before_validation' do
    describe '#normalize_domain_lists' do
      let(:setting) { build(:namespace_ai_settings) }

      it 'lowercases allowed_domains before validation' do
        setting.allowed_domains = ['EXAMPLE.COM', 'GitLab.Com']
        setting.valid?
        expect(setting.allowed_domains).to match_array(['example.com', 'gitlab.com'])
      end

      it 'lowercases denied_domains before validation' do
        setting.denied_domains = ['EVIL.COM', 'Bad.Org']
        setting.valid?
        expect(setting.denied_domains).to match_array(['evil.com', 'bad.org'])
      end
    end
  end

  describe '.with_foundational_agents_switch_off_and_agent_on' do
    let_it_be(:group) { create(:group) }
    let_it_be_with_reload(:setting) do
      create(:namespace_ai_settings, namespace: group, foundational_agents_default_enabled: false)
    end

    include_context 'with mocked Foundational Chat Agents'

    subject(:settings) { described_class.with_foundational_agents_switch_off_and_agent_on }

    it 'returns the top-level group with the switch off and an agent explicitly on' do
      create(:namespace_foundational_agent_statuses, namespace: group, reference: 'agent_1', enabled: true)

      expect(settings).to contain_exactly(setting)
    end

    it 'returns the group whose switch was never set' do
      setting.update!(foundational_agents_default_enabled: nil)
      create(:namespace_foundational_agent_statuses, namespace: group, reference: 'agent_1', enabled: true)

      expect(settings).to contain_exactly(setting)
    end

    it 'skips a group whose agents are all explicitly off' do
      create(:namespace_foundational_agent_statuses, namespace: group, reference: 'agent_1', enabled: false)

      expect(settings).to be_empty
    end

    it 'skips a group with the switch on' do
      setting.update!(foundational_agents_default_enabled: true)
      create(:namespace_foundational_agent_statuses, namespace: group, reference: 'agent_1', enabled: true)

      expect(settings).to be_empty
    end

    it 'skips subgroups and user namespaces' do
      [create(:group, parent: group), create(:user_namespace)].each do |namespace|
        create(:namespace_ai_settings, namespace: namespace, foundational_agents_default_enabled: false)
        create(:namespace_foundational_agent_statuses, namespace: namespace, reference: 'agent_1', enabled: true)
      end

      expect(settings).to be_empty
    end
  end

  describe 'factory' do
    it 'has a valid factory' do
      expect(build(:namespace_ai_settings)).to be_valid
    end
  end
end
