# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Mutation.vulnerabilityDismiss", feature_category: :vulnerability_management do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:user) }
  let_it_be(:project) { create(:project, :in_group) }
  let_it_be(:vulnerability) { create(:vulnerability, :with_findings, project: project) }

  let(:arguments) do
    {
      id: vulnerability.to_global_id.to_s,
      comment: "A comment"
    }
  end

  describe 'granular PAT authorization' do
    before_all do
      project.add_maintainer(current_user)
    end

    before do
      stub_licensed_features(security_dashboard: true)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', :dismiss_vulnerability do
      let(:user) { current_user }
      let(:boundary_object) { project }
      let(:authz_mutation) { graphql_mutation(:vulnerability_dismiss, arguments, 'errors') }
      let(:request) { post_graphql_mutation(authz_mutation, token: { personal_access_token: pat }) }
    end
  end

  context 'when the comment exceeds the maximum length' do
    before_all do
      project.add_maintainer(current_user)
    end

    before do
      stub_licensed_features(security_dashboard: true)
    end

    let(:arguments) do
      {
        id: vulnerability.to_global_id.to_s,
        comment: 'a' * (::Vulnerabilities::StateTransition::COMMENT_MAX_LENGTH + 1)
      }
    end

    subject(:mutation) { graphql_mutation(:vulnerability_dismiss, arguments) }

    it 'returns a validation error and does not write a state transition' do
      expect { post_graphql_mutation(mutation, current_user: current_user) }
        .not_to change { Vulnerabilities::StateTransition.count }

      expect(graphql_errors).to include(a_hash_including('message' => include('too long')))
    end
  end
end
