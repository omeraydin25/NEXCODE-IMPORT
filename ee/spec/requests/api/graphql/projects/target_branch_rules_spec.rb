# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Project target branch rules', feature_category: :code_review_workflow do
  include GraphqlHelpers

  let_it_be(:project) { create(:project, :private) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:target_branch_rule) { create(:target_branch_rule, project: project) }

  let(:query) do
    graphql_query_for(:project, { full_path: project.full_path }, 'targetBranchRules { nodes { name targetBranch } }')
  end

  before do
    stub_licensed_features(target_branch_rules: true)
  end

  it 'returns the target branch rules of the project' do
    post_graphql(query, current_user: user)

    expect(graphql_data_at(:project, :target_branch_rules, :nodes))
      .to contain_exactly({ 'name' => target_branch_rule.name, 'targetBranch' => target_branch_rule.target_branch })
  end

  describe 'granular PAT authorization' do
    let(:boundary_object) { project }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_project, :read_target_branch_rule]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project] }
      let(:field_data_path) { %i[project target_branch_rules] }
    end

    context 'when a granular token reads the project and its target branch rules' do
      let(:pat) do
        create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project),
          permissions: %w[read_project read_target_branch_rule])
      end

      it 'returns the target branch rules', :aggregate_failures do
        request

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :target_branch_rules, :nodes))
          .to contain_exactly({ 'name' => target_branch_rule.name, 'targetBranch' => target_branch_rule.target_branch })
      end
    end
  end
end
