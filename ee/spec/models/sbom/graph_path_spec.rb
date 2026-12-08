# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sbom::GraphPath, feature_category: :dependency_management do
  let_it_be(:project) { create(:project) }

  describe 'validations' do
    it { is_expected.to validate_presence_of(:path_length) }
  end

  describe 'associations' do
    it { is_expected.to belong_to(:ancestor).required }
    it { is_expected.to belong_to(:descendant).required }
    it { is_expected.to belong_to(:project) }
  end

  describe '.latest_graph_timestamp' do
    subject { described_class.latest_graph_timestamp(project.id) }

    context 'when the project has no graph' do
      it { is_expected.to be_nil }
    end

    context 'when the project has graphs at several timestamps' do
      let_it_be(:old_path) { create(:sbom_graph_path, project: project, created_at: 2.hours.ago) }
      let_it_be(:new_path) { create(:sbom_graph_path, project: project, created_at: 1.hour.ago) }
      let_it_be(:other_project_path) { create(:sbom_graph_path) }

      it { is_expected.to eq(new_path.reload.created_at) }
    end
  end

  describe '.graph_edges' do
    subject(:graph_edges) do
      described_class.graph_edges(project.id, direct_path.created_at, expected_count: expected_count)
    end

    let_it_be(:old_path) { create(:sbom_graph_path, project: project, created_at: 2.hours.ago) }
    let_it_be(:direct_path) { create(:sbom_graph_path, project: project, created_at: 1.hour.ago) }
    let_it_be(:transitive_path) do
      create(:sbom_graph_path, project: project, path_length: 2, top_level_ancestor: true,
        created_at: direct_path.created_at)
    end

    let_it_be(:other_project_path) { create(:sbom_graph_path, created_at: direct_path.created_at) }

    context 'when the row count matches' do
      let(:expected_count) { 2 }

      it 'returns the edges of every row of the graph' do
        expect(graph_edges).to contain_exactly(
          [direct_path.ancestor_id, direct_path.descendant_id, 1, false],
          [transitive_path.ancestor_id, transitive_path.descendant_id, 2, true]
        )
      end
    end

    context 'when the row count differs' do
      let(:expected_count) { 3 }

      it { is_expected.to be_nil }
    end
  end

  context 'with loose foreign key on sbom_graph_paths.project_id' do
    it_behaves_like 'cleanup by a loose foreign key' do
      let_it_be(:parent) { create(:project) }
      let_it_be(:model) { create(:sbom_graph_path, project: parent) }
    end
  end
end
