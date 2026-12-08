# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Mutation.securityFindingDismiss', feature_category: :vulnerability_management do
  include GraphqlHelpers

  let_it_be(:security_finding) { create(:security_finding, :with_finding_data) }
  let_it_be(:current_user) { create(:user) }

  let(:comment) { 'Dismissal Feedback' }
  let(:mutation_input) do
    { uuid: security_finding.uuid.to_s, comment: comment, dismissal_reason: 'USED_IN_TESTS' }
  end

  let(:mutation) do
    graphql_mutation(:security_finding_dismiss, mutation_input) do
      <<~QL
        clientMutationId
        errors
        uuid
        securityFinding {
          uuid
        }
      QL
    end
  end

  subject(:run_mutation) { post_graphql_mutation(mutation, current_user: current_user) }

  context 'when the user has access' do
    before_all do
      security_finding.project.add_maintainer(current_user)
    end

    before do
      stub_licensed_features(security_dashboard: true)
    end

    let(:mutation_response) { graphql_mutation_response(:security_finding_dismiss) }

    it 'dismisses the finding' do
      run_mutation

      expect(graphql_errors).to be_blank
      expect(mutation_response['errors']).to be_empty
      expect(mutation_response['uuid']).to eq(security_finding.uuid)
      expect(mutation_response['securityFinding']['uuid']).to eq(security_finding.uuid)
    end

    context 'when the comment exceeds the maximum length' do
      let(:comment) { 'a' * (::Vulnerabilities::StateTransition::COMMENT_MAX_LENGTH + 1) }

      it 'returns a validation error and does not write a state transition' do
        expect { run_mutation }.not_to change { Vulnerabilities::StateTransition.count }

        expect(graphql_errors).to include(a_hash_including('message' => include('too long')))
      end
    end
  end

  describe 'fine-grained token authorization' do
    let_it_be(:user) { create(:user, maintainer_of: security_finding.project) }

    let(:boundary_object) { security_finding.project }
    let(:mutation_name) { :security_finding_dismiss }
    let(:input_without_path) { mutation_input }

    before do
      stub_licensed_features(security_dashboard: true)
    end

    def observed_state
      security_finding.reset.state
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', :dismiss_vulnerability do
      let(:authz_mutation) do
        graphql_mutation(mutation_name, input_without_path.merge(project_path: boundary_object.full_path), 'errors')
      end

      let(:request) { post_graphql_mutation(authz_mutation, token: { personal_access_token: pat }) }
    end

    it_behaves_like 'a security finding mutation with an optional project path', :dismiss_vulnerability
  end
end
