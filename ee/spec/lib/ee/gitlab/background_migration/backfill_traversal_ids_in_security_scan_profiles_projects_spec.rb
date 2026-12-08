# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::BackgroundMigration::BackfillTraversalIdsInSecurityScanProfilesProjects,
  feature_category: :security_asset_inventories do
  let(:security_scan_profiles_table) { table(:security_scan_profiles, database: :sec) }
  let(:security_scan_profiles_projects_table) { table(:security_scan_profiles_projects, database: :sec) }
  let(:organizations_table) { table(:organizations) }
  let(:namespaces_table) { table(:namespaces) }
  let(:projects_table) { table(:projects) }

  let(:organization) { organizations_table.create!(name: 'organization', path: 'organization') }

  let(:migration_instance) do
    described_class.new(
      start_cursor: [security_scan_profiles_projects_table.minimum(:id)],
      end_cursor: [security_scan_profiles_projects_table.maximum(:id)],
      batch_table: :security_scan_profiles_projects,
      batch_column: :id,
      sub_batch_size: 100,
      pause_ms: 0,
      connection: SecApplicationRecord.connection
    )
  end

  subject(:perform_migration) { migration_instance.perform }

  def create_namespace(type:, name:, parent: nil)
    namespace = namespaces_table.create!(
      name: name, path: name, type: type, parent_id: parent&.id,
      organization_id: organization.id, traversal_ids: []
    )
    namespace.tap { |ns| ns.update!(traversal_ids: (parent&.traversal_ids || []) + [ns.id]) }
  end

  def create_group(name:, parent: nil)
    create_namespace(type: 'Group', name: name, parent: parent)
  end

  def create_project(name:, namespace:)
    project_namespace = create_namespace(type: 'Project', name: "#{name}-ns", parent: namespace)
    projects_table.create!(
      name: name, path: name, namespace_id: namespace.id,
      project_namespace_id: project_namespace.id, organization_id: organization.id
    )
  end

  def create_scan_profile(name:, namespace:)
    security_scan_profiles_table.create!(namespace_id: namespace.id, scan_type: 0, name: name)
  end

  def create_scan_profile_project(project_id:, scan_profile_id:, traversal_ids: [])
    security_scan_profiles_projects_table.create!(
      project_id: project_id,
      security_scan_profile_id: scan_profile_id,
      traversal_ids: traversal_ids
    )
  end

  describe '#perform' do
    let(:root_group) { create_group(name: 'root') }
    let(:subgroup) { create_group(name: 'subgroup', parent: root_group) }
    let(:nested_subgroup) { create_group(name: 'nested', parent: subgroup) }

    let(:root_project) { create_project(name: 'root-project', namespace: root_group) }
    let(:nested_project) { create_project(name: 'nested-project', namespace: nested_subgroup) }
    let(:correct_project) { create_project(name: 'already-correct', namespace: subgroup) }
    let(:stale_project) { create_project(name: 'stale', namespace: subgroup) }

    let(:profile_a) { create_scan_profile(name: 'profile-a', namespace: root_group) }
    let(:profile_b) { create_scan_profile(name: 'profile-b', namespace: root_group) }

    context 'with rows that have not been backfilled' do
      let!(:root_row) do
        create_scan_profile_project(project_id: root_project.id, scan_profile_id: profile_a.id)
      end

      let!(:nested_row) do
        create_scan_profile_project(project_id: nested_project.id, scan_profile_id: profile_a.id)
      end

      let!(:correct_row) do
        create_scan_profile_project(
          project_id: correct_project.id, scan_profile_id: profile_a.id, traversal_ids: subgroup.traversal_ids
        )
      end

      # A row left behind by a transfer that happened before the sync shipped.
      let!(:stale_row) do
        create_scan_profile_project(
          project_id: stale_project.id, scan_profile_id: profile_a.id, traversal_ids: [root_group.id]
        )
      end

      let!(:orphan_row) do
        create_scan_profile_project(project_id: non_existing_record_id, scan_profile_id: profile_a.id)
      end

      let!(:second_row) do
        create_scan_profile_project(project_id: nested_project.id, scan_profile_id: profile_b.id)
      end

      it 'writes each project namespace traversal_ids onto its rows', :aggregate_failures do
        perform_migration

        expect(root_row.reload.traversal_ids).to eq(root_group.traversal_ids)
        expect(nested_row.reload.traversal_ids).to eq(nested_subgroup.traversal_ids)
        expect(correct_row.reload.traversal_ids).to eq(subgroup.traversal_ids)
        expect(stale_row.reload.traversal_ids).to eq(subgroup.traversal_ids)
        expect(second_row.reload.traversal_ids).to eq(nested_subgroup.traversal_ids)
      end

      it 'leaves a row whose project no longer exists untouched' do
        expect { perform_migration }.not_to change { orphan_row.reload.traversal_ids }
      end
    end

    # The transfer sync writes the same column, so a row it moved mid-run must keep
    # the fresher value rather than being reverted to what this job read earlier.
    context 'when a row changes between the read and the write' do
      let!(:row) do
        create_scan_profile_project(project_id: nested_project.id, scan_profile_id: profile_a.id)
      end

      it 'does not overwrite the concurrent value' do
        allow(migration_instance).to receive(:rows_to_values_sql).and_wrap_original do |original, rows|
          row.update!(traversal_ids: [root_group.id])
          original.call(rows)
        end

        perform_migration

        expect(row.reload.traversal_ids).to eq([root_group.id])
      end
    end

    context 'when every row already holds the correct value' do
      let!(:correct_row) do
        create_scan_profile_project(
          project_id: correct_project.id, scan_profile_id: profile_a.id, traversal_ids: subgroup.traversal_ids
        )
      end

      it 'issues no update' do
        expect(SecApplicationRecord.connection).not_to receive(:execute)

        perform_migration
      end
    end
  end
end
