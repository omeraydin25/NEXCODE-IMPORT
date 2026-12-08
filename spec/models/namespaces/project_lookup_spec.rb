# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Namespaces::ProjectLookup, feature_category: :groups_and_projects do
  describe '.group_by_namespace_traversal_ids' do
    let_it_be(:group) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:group_project) { create(:project, namespace: group) }
    let_it_be(:other_group_project) { create(:project, namespace: group) }
    let_it_be(:subgroup_project) { create(:project, namespace: subgroup) }

    it 'groups the given project ids by the traversal ids of their namespace' do
      result = described_class.group_by_namespace_traversal_ids(
        [group_project.id, other_group_project.id, subgroup_project.id]
      )

      expect(result).to match(
        [group.id] => contain_exactly(group_project.id, other_group_project.id),
        [group.id, subgroup.id] => [subgroup_project.id]
      )
    end

    it 'returns an empty hash when there are no projects' do
      expect(described_class.group_by_namespace_traversal_ids([])).to eq({})
    end
  end

  describe '.root_ids_for' do
    let_it_be(:group1) { create(:group) }
    let_it_be(:group2) { create(:group) }
    let_it_be(:group1_project) { create(:project, namespace: group1) }
    let_it_be(:group2_project) { create(:project, namespace: group2) }
    let_it_be(:subgroup) { create(:group, parent: group1) }
    let_it_be(:subgroup_project) { create(:project, namespace: subgroup) }

    it 'returns unique root namespace ids for given project ids', :aggregate_failures do
      expect(described_class.root_ids_for([group1_project.id, subgroup_project.id])).to match_array([group1.id])
      expect(described_class.root_ids_for([group2_project.id])).to eq([group2.id])
      expect(described_class.root_ids_for([subgroup_project.id])).to eq([group1.id])
    end

    it 'returns empty array when project_ids is nil' do
      expect(described_class.root_ids_for(nil)).to be_empty
    end

    it 'returns empty array when project_ids is empty' do
      expect(described_class.root_ids_for([])).to be_empty
    end

    it 'handles non-existent project ids' do
      expect(described_class.root_ids_for([non_existing_record_id])).to be_empty
    end
  end

  describe '.root_namespace_ids_by_project_ids' do
    let_it_be(:group1) { create(:group) }
    let_it_be(:group_project) { create(:project, namespace: group1) }

    let_it_be(:group2) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: group2) }
    let_it_be(:subgroup_project) { create(:project, namespace: subgroup) }

    let_it_be(:user) { create(:user, :with_namespace) }
    let_it_be(:personal_project) { create(:project, namespace: user.namespace) }

    let(:project_ids) { [group_project.id, subgroup_project.id, personal_project.id] }

    subject(:root_namespace_ids_by_project_ids) do
      described_class.root_namespace_ids_by_project_ids(project_ids)
    end

    it 'returns a hash mapping each project id to its root namespace id' do
      expect(root_namespace_ids_by_project_ids).to eq({
        group_project.id => group1.id,
        subgroup_project.id => group2.id,
        personal_project.id => user.namespace.id
      })
    end

    context 'when given project_ids is nil' do
      let(:project_ids) { nil }

      it { is_expected.to eq({}) }
    end

    context 'when given project_ids is an empty array' do
      let(:project_ids) { [] }

      it { is_expected.to eq({}) }
    end

    context 'when project_ids includes a non-existent record' do
      let(:project_ids) { [group_project.id, non_existing_record_id] }

      it 'excludes non-existent project ids' do
        expect(root_namespace_ids_by_project_ids).to eq(group_project.id => group1.id)
      end
    end

    context 'when the number of project_ids is greater than the allowed MAX_PLUCK' do
      before do
        stub_const('Project::MAX_PLUCK', 2)
      end

      it 'fetches the results in batches and merges them' do
        control = ActiveRecord::QueryRecorder.new do
          described_class.root_namespace_ids_by_project_ids([group_project.id])
        end

        batched = ActiveRecord::QueryRecorder.new do
          expect(root_namespace_ids_by_project_ids).to eq({
            group_project.id => group1.id,
            subgroup_project.id => group2.id,
            personal_project.id => user.namespace.id
          })
        end

        expect(batched.count).to eq(control.count + 1)
      end
    end
  end

  describe '.root_namespace_id_subquery' do
    let_it_be(:group) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:subgroup_project) { create(:project, namespace: subgroup) }

    let_it_be(:other_group) { create(:group) }
    let_it_be(:other_group_project) { create(:project, namespace: other_group) }

    it 'selects the root namespace id of each given project' do
      subquery = described_class.root_namespace_id_subquery([subgroup_project.id, other_group_project.id])

      expect(Namespace.id_in(subquery)).to contain_exactly(group, other_group)
    end

    it 'selects the user namespace id for a personal project' do
      user = create(:user, :with_namespace)
      personal_project = create(:project, namespace: user.namespace)

      expect(Namespace.id_in(described_class.root_namespace_id_subquery(personal_project.id)))
        .to contain_exactly(user.namespace)
    end

    it 'selects nothing for a non-existent project id' do
      expect(Namespace.id_in(described_class.root_namespace_id_subquery(non_existing_record_id))).to be_empty
    end
  end
end
