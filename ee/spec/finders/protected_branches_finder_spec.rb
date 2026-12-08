# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ProtectedBranchesFinder, feature_category: :source_code_management do
  let_it_be_with_reload(:group) { create(:group) }
  let_it_be_with_reload(:project) { create(:project, namespace: group) }

  let_it_be(:project_protected_branch) { create(:protected_branch, project: project) }
  let_it_be(:another_project_protected_branch) { create(:protected_branch, project: project) }
  let_it_be(:group_protected_branch) { create(:protected_branch, project: nil, group: group) }
  let_it_be(:another_group_protected_branch) { create(:protected_branch, project: nil, group: group) }

  let(:params) { {} }

  subject(:execute) { described_class.new(entity, params).execute }

  before do
    stub_licensed_features(group_protected_branches: true)
  end

  describe '#execute' do
    context 'with a project entity, when group_protected_branches is licensed' do
      let(:entity) { project }

      it 'includes the group protected branches' do
        expect(execute).to match_array(
          [
            project_protected_branch, another_project_protected_branch,
            group_protected_branch, another_group_protected_branch
          ]
        )
      end

      context 'when search param is present' do
        let(:params) { { search: group_protected_branch.name } }

        it 'filters by search param' do
          expect(execute).to eq([group_protected_branch])
        end
      end
    end
  end
end
