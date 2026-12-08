# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::BackgroundMigration::BackfillAiGovernanceSettingsOnProjectSettings, feature_category: :ai_governance do
  let(:namespaces) { table(:namespaces) }
  let(:projects) { table(:projects) }
  let(:project_settings) { table(:project_settings) }

  let(:sub_settings) do
    %w[
      ai_governance_dap_dashboard_enabled
      ai_governance_external_agents_dashboard_enabled
      ai_governance_mcp_auditing_enabled
    ]
  end

  let(:all_settings) { ['ai_governance_enabled', *sub_settings] }

  let!(:organization) { table(:organizations).create!(name: 'Default', path: 'default') }
  let!(:group) do
    namespaces.create!(name: 'group', path: 'group', type: 'Group', organization_id: organization.id)
  end

  describe '#perform', :aggregate_failures do
    it 'turns on every AI Governance setting when storage is true' do
      project = create_project(ai_audit_events_storage_enabled: true)

      perform_migration

      expect(settings_for(project).values).to all(be(true))
    end

    it 'turns on ai_governance_enabled when it is the only setting that differs' do
      project = create_project(ai_audit_events_storage_enabled: true, **sub_settings.index_with(true))

      perform_migration

      expect(settings_for(project)['ai_governance_enabled']).to be(true)
    end

    it 'turns on a sub-setting when it is the only setting that differs' do
      projects_by_setting = sub_settings.index_with do |setting|
        create_project(ai_audit_events_storage_enabled: true, **all_settings.index_with(true), setting => false)
      end

      perform_migration

      projects_by_setting.each do |setting, project|
        expect(settings_for(project)[setting]).to be(true)
      end
    end

    it 'turns off the sub-settings and leaves ai_governance_enabled unchanged when storage is false' do
      disabled = create_project(ai_audit_events_storage_enabled: false, ai_governance_enabled: false)
      enabled = create_project(ai_audit_events_storage_enabled: false, **all_settings.index_with(true))

      perform_migration

      expect(settings_for(disabled).values).to all(be(false))
      expect(settings_for(enabled).slice(*sub_settings).values).to all(be(false))
      expect(settings_for(enabled)['ai_governance_enabled']).to be(true)
    end

    # update_all doesn't set updated_at, but every UPDATE writes a new tuple and so changes ctid.
    it 'does not rewrite rows that already match' do
      enabled = create_project(ai_audit_events_storage_enabled: true, **all_settings.index_with(true))
      disabled = create_project(ai_audit_events_storage_enabled: false)
      governed = create_project(ai_audit_events_storage_enabled: false, ai_governance_enabled: true)

      expect { perform_migration }
        .to not_change { ctid_for(enabled) }
        .and not_change { ctid_for(disabled) }
        .and not_change { ctid_for(governed) }
    end

    it 'does not update rows outside the cursor range' do
      in_range = create_project(ai_audit_events_storage_enabled: true)
      out_of_range = create_project(ai_audit_events_storage_enabled: true)

      perform_migration(end_cursor: [in_range.id])

      expect(settings_for(in_range).values).to all(be(true))
      expect(settings_for(out_of_range).values).to all(be(false))
    end
  end

  def perform_migration(end_cursor: [project_settings.maximum(:project_id)])
    described_class.new(
      start_cursor: [project_settings.minimum(:project_id)],
      end_cursor: end_cursor,
      batch_table: :project_settings,
      batch_column: :project_id,
      sub_batch_size: 100,
      pause_ms: 0,
      connection: ApplicationRecord.connection
    ).perform
  end

  def settings_for(project)
    project_settings.find_by(project_id: project.id).attributes.slice(*all_settings)
  end

  def ctid_for(project)
    project_settings.where(project_id: project.id).pick(Arel.sql('ctid::text'))
  end

  def create_project(**settings)
    path = "project-#{SecureRandom.hex(4)}"
    project_namespace = namespaces.create!(name: path, path: path, type: 'Project', parent_id: group.id,
      organization_id: organization.id)
    project = projects.create!(name: path, path: path, namespace_id: group.id,
      project_namespace_id: project_namespace.id, organization_id: organization.id)
    project_settings.create!(project_id: project.id, **settings)
    project
  end
end
