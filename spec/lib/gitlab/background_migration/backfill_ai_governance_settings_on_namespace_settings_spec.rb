# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::BackgroundMigration::BackfillAiGovernanceSettingsOnNamespaceSettings, feature_category: :ai_governance do
  let(:organizations) { table(:organizations) }
  let(:namespaces) { table(:namespaces) }
  let(:namespace_settings) { table(:namespace_settings) }

  let(:sub_settings) do
    %w[
      ai_governance_dap_dashboard_enabled
      ai_governance_external_agents_dashboard_enabled
      ai_governance_mcp_auditing_enabled
    ]
  end

  let(:all_settings) { ['ai_governance_enabled', *sub_settings] }
  let(:lock_columns) { ['lock_ai_audit_events_storage_enabled', *all_settings.map { |s| "lock_#{s}" }] }

  let!(:organization) { organizations.create!(name: 'Default', path: 'default') }

  describe '#perform', :aggregate_failures do
    context 'when storage is true' do
      it 'turns on every AI Governance setting' do
        unset = create_namespace(ai_audit_events_storage_enabled: true)
        disabled = create_namespace(ai_audit_events_storage_enabled: true, **all_settings.index_with(false))

        perform_migration

        expect(settings_for(unset, all_settings).values).to all(be(true))
        expect(settings_for(disabled, all_settings).values).to all(be(true))
      end

      it 'turns on ai_governance_enabled when it is the only setting that differs' do
        unset = create_namespace(ai_audit_events_storage_enabled: true, **sub_settings.index_with(true))
        disabled = create_namespace(ai_audit_events_storage_enabled: true, ai_governance_enabled: false,
          **sub_settings.index_with(true))

        perform_migration

        expect(setting_for(unset).ai_governance_enabled).to be(true)
        expect(setting_for(disabled).ai_governance_enabled).to be(true)
      end

      it 'turns on a sub-setting when it is the only setting that differs' do
        namespaces_by_setting = sub_settings.index_with do |setting|
          create_namespace(ai_audit_events_storage_enabled: true, **all_settings.index_with(true), setting => false)
        end

        perform_migration

        namespaces_by_setting.each do |setting, namespace|
          expect(setting_for(namespace)[setting]).to be(true)
        end
      end
    end

    context 'when storage is false' do
      it 'turns off the sub-settings and leaves ai_governance_enabled unchanged' do
        unset = create_namespace(ai_audit_events_storage_enabled: false)
        enabled = create_namespace(ai_audit_events_storage_enabled: false, **all_settings.index_with(true))

        perform_migration

        expect(settings_for(unset, sub_settings).values).to all(be(false))
        expect(setting_for(unset).ai_governance_enabled).to be_nil
        expect(settings_for(enabled, sub_settings).values).to all(be(false))
        expect(setting_for(enabled).ai_governance_enabled).to be(true)
      end
    end

    context 'when storage is NULL' do
      it 'leaves every setting unchanged' do
        unset = create_namespace(ai_audit_events_storage_enabled: nil)
        set = create_namespace(ai_audit_events_storage_enabled: nil, ai_governance_enabled: false,
          ai_governance_dap_dashboard_enabled: true)

        expect { perform_migration }
          .to not_change { settings_for(unset, all_settings) }
          .and not_change { settings_for(set, all_settings) }
      end
    end

    it 'gives a subgroup that opted out explicit false sub-settings under a parent that opted in' do
      parent = create_namespace(ai_audit_events_storage_enabled: true)
      subgroup = create_namespace(parent_id: parent.id, ai_audit_events_storage_enabled: false)

      perform_migration

      expect(settings_for(parent, all_settings).values).to all(be(true))
      expect(settings_for(subgroup, sub_settings).values).to all(be(false))
      expect(setting_for(subgroup).ai_governance_enabled).to be_nil
    end

    it 'leaves every lock unchanged' do
      locked = create_namespace(ai_audit_events_storage_enabled: true, **lock_columns.index_with(true))
      unlocked = create_namespace(ai_audit_events_storage_enabled: false)

      expect { perform_migration }
        .to not_change { settings_for(locked, lock_columns) }
        .and not_change { settings_for(unlocked, lock_columns) }
    end

    # update_all doesn't set updated_at, but every UPDATE writes a new tuple and so changes ctid.
    it 'does not rewrite rows that already match' do
      enabled = create_namespace(ai_audit_events_storage_enabled: true, **all_settings.index_with(true))
      disabled = create_namespace(ai_audit_events_storage_enabled: false, **sub_settings.index_with(false))

      expect { perform_migration }
        .to not_change { ctid_for(enabled) }
        .and not_change { ctid_for(disabled) }
    end

    it 'does not update rows outside the cursor range' do
      in_range = create_namespace(ai_audit_events_storage_enabled: true)
      out_of_range = create_namespace(ai_audit_events_storage_enabled: true)

      perform_migration(end_cursor: [in_range.id])

      expect(settings_for(in_range, all_settings).values).to all(be(true))
      expect(settings_for(out_of_range, all_settings).values).to all(be_nil)
    end
  end

  def perform_migration(end_cursor: [namespace_settings.maximum(:namespace_id)])
    described_class.new(
      start_cursor: [namespace_settings.minimum(:namespace_id)],
      end_cursor: end_cursor,
      batch_table: :namespace_settings,
      batch_column: :namespace_id,
      sub_batch_size: 100,
      pause_ms: 0,
      connection: ApplicationRecord.connection
    ).perform
  end

  def setting_for(namespace)
    namespace_settings.find_by(namespace_id: namespace.id)
  end

  def settings_for(namespace, columns)
    setting_for(namespace).attributes.slice(*columns)
  end

  def ctid_for(namespace)
    namespace_settings.where(namespace_id: namespace.id).pick(Arel.sql('ctid::text'))
  end

  def create_namespace(parent_id: nil, type: 'Group', **settings)
    path = "namespace-#{SecureRandom.hex(4)}"
    namespace = namespaces.create!(name: path, path: path, type: type, parent_id: parent_id,
      organization_id: organization.id)
    namespace_settings.create!(namespace_id: namespace.id, **settings)
    namespace
  end
end
