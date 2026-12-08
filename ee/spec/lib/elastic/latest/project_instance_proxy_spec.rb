# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Elastic::Latest::ProjectInstanceProxy, :elastic_helpers, feature_category: :global_search do
  let_it_be(:project) { create(:project) }

  let(:schema_version) { 26_03 }

  subject(:proxy) { described_class.new(project) }

  before do
    stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)
    ensure_elasticsearch_index! # ensure objects are indexed
    allow(::Elastic::DataMigrationService).to receive(:migration_has_finished?).and_return(true)
  end

  describe '#as_indexed_json' do
    it 'contains the expected mappings' do
      result = proxy.as_indexed_json.with_indifferent_access.keys
      project_proxy = Elastic::Latest::ApplicationClassProxy.new(Project, use_separate_indices: true)
      # readme_content is not populated by as_indexed_json
      expected_keys = project_proxy.mappings.to_hash[:properties].keys.map(&:to_s) - ['readme_content']

      expect(result).to match_array(expected_keys)
    end

    it 'serializes project as hash' do
      result = proxy.as_indexed_json.with_indifferent_access

      expect(result).to include(
        id: project.id,
        name: project.name,
        path: project.path,
        description: project.description,
        namespace_id: project.namespace_id,
        created_at: project.created_at,
        updated_at: project.updated_at,
        archived: project.self_or_ancestors_archived?,
        active: project.self_and_ancestors_active?,
        last_activity_at: project.last_activity_at,
        name_with_namespace: project.name_with_namespace,
        path_with_namespace: project.path_with_namespace,
        traversal_ids: project.elastic_namespace_ancestry,
        type: 'project',
        visibility_level: project.visibility_level,
        schema_version: schema_version,
        ci_catalog: project.catalog_resource.present?
      )
    end

    describe 'organization data' do
      it 'indexes the organization and its namespace hierarchy' do
        result = proxy.as_indexed_json.with_indifferent_access

        expect(result).to include(
          organization_id: project.organization_id,
          organization_traversal_ids: "#{project.organization_id}/#{project.elastic_namespace_ancestry}"
        )
      end

      context 'when the mapping migration has not finished' do
        before do
          # Migrations finish in order, so a later one cannot have finished first.
          allow(::Elastic::DataMigrationService).to receive(:migration_has_finished?)
            .with(described_class::ORGANIZATION_FIELDS_MIGRATION).and_return(false)
          allow(::Elastic::DataMigrationService).to receive(:migration_has_finished?)
            .with(described_class::ACTIVE_FIELD_MIGRATION).and_return(false)
        end

        it 'indexes neither field and keeps the previous schema version' do
          result = proxy.as_indexed_json.with_indifferent_access

          expect(result.keys).not_to include('organization_id', 'organization_traversal_ids')
          expect(result[:schema_version]).to eq(26_01)
        end
      end
    end

    context 'when the active mapping migration has not finished' do
      before do
        allow(::Elastic::DataMigrationService).to receive(:migration_has_finished?)
          .with(described_class::ACTIVE_FIELD_MIGRATION).and_return(false)
      end

      it 'does not index active and keeps the previous schema version' do
        result = proxy.as_indexed_json.with_indifferent_access

        expect(result.keys).not_to include('active')
        expect(result[:schema_version]).to eq(26_02)
      end
    end

    describe 'active' do
      let_it_be_with_reload(:parent) { create(:group) }
      let_it_be(:subgroup) { create(:group, parent: parent) }

      let_it_be_with_refind(:target) { create(:project, group: subgroup) }

      shared_examples 'matches Project#self_and_ancestors_active?' do |expected|
        it 'indexes the same value with and without preloading' do
          preloaded = Project.id_in(target.id).preload_for_indexing.first

          expect(target.self_and_ancestors_active?).to be(expected)
          expect(described_class.new(target).as_indexed_json['active']).to be(expected)
          expect(described_class.new(preloaded).as_indexed_json['active']).to be(expected)
        end
      end

      context 'when the project and its ancestors are active' do
        it_behaves_like 'matches Project#self_and_ancestors_active?', true
      end

      context 'when the project is archived' do
        let_it_be(:target) { create(:project, :archived, group: subgroup) }

        it_behaves_like 'matches Project#self_and_ancestors_active?', false
      end

      context 'when the project is aimed for deletion' do
        let_it_be(:target) { create(:project, :aimed_for_deletion, group: subgroup) }

        it_behaves_like 'matches Project#self_and_ancestors_active?', false
      end

      context 'when an ancestor group is archived' do
        before do
          parent.namespace_settings.update!(archived: true)
        end

        it_behaves_like 'matches Project#self_and_ancestors_active?', false
      end

      context 'when an ancestor group is scheduled for deletion' do
        let_it_be(:target) { create(:project, group: create(:group, parent: create(:group_with_deletion_schedule))) }

        it_behaves_like 'matches Project#self_and_ancestors_active?', false
      end

      context 'when the project is in a user namespace' do
        let_it_be(:target) { create(:project) }

        it_behaves_like 'matches Project#self_and_ancestors_active?', true
      end

      it 'reads the ancestor state from the preloaded namespace settings' do
        preloaded = Project.id_in(target.id).preload_for_indexing.first
        proxy = described_class.new(preloaded)

        expect { proxy.as_indexed_json }.not_to exceed_query_limit(0).for_query(/group_deletion_schedules/)
      end
    end

    context 'when project does not have an owner' do
      it 'does not throw an exception' do
        allow(project).to receive(:owner).and_return(nil)

        result = proxy.as_indexed_json.with_indifferent_access

        expect(result[:owner_id]).to be_nil
      end
    end
  end

  describe '#es_parent' do
    let_it_be(:group) { create(:group) }
    let_it_be(:target) { create(:project, group: group) }

    subject(:es_parent) { described_class.new(target).es_parent }

    it 'is the root namespace id' do
      expect(es_parent).to eq("n_#{group.id}")
    end
  end
end
