# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.project(fullPath).securityPolicies', feature_category: :security_policy_management do
  include GraphqlHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:policy_management_project) { create(:project, :repository) }
  let_it_be(:user) { create(:user, developer_of: project) }

  let_it_be(:policy_configuration) do
    create(:security_orchestration_policy_configuration,
      security_policy_management_project: policy_management_project,
      project: project)
  end

  let_it_be(:policy_yaml) do
    build(:orchestration_policy_yaml, approval_policy: [
      build(:approval_policy, name: 'Enabled policy', enabled: true),
      build(:approval_policy, name: 'Disabled policy', enabled: false)
    ])
  end

  let(:query) do
    graphql_query_for(:project, { full_path: project.full_path },
      query_graphql_field(:security_policies, arguments, 'nodes { name enabled }'))
  end

  subject(:policy_names) { graphql_data_at(:project, :securityPolicies, :nodes, :name) }

  before do
    stub_licensed_features(security_orchestration_policies: true)
    allow_next_instance_of(Repository) do |repository|
      allow(repository).to receive(:blob_data_at).and_return(policy_yaml)
    end

    post_graphql(query, current_user: user)
  end

  context 'when enabled argument is not provided' do
    let(:arguments) { {} }

    it 'returns enabled and disabled policies' do
      expect(policy_names).to contain_exactly('Enabled policy', 'Disabled policy')
    end
  end

  context 'when enabled argument is true' do
    let(:arguments) { { enabled: true } }

    it 'returns only enabled policies' do
      expect(policy_names).to contain_exactly('Enabled policy')
    end
  end

  context 'when enabled argument is false' do
    let(:arguments) { { enabled: false } }

    it 'returns only disabled policies' do
      expect(policy_names).to contain_exactly('Disabled policy')
    end
  end
end
