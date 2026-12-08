# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Mutation.vulnerabilitiesSeverityOverride', feature_category: :vulnerability_management do
  include GraphqlHelpers

  let_it_be(:project) { create(:project, :in_group) }
  let_it_be(:other_project) { create(:project) }
  let_it_be(:current_user) { create(:user, maintainer_of: [project, other_project]) }
  let_it_be_with_reload(:vulnerability) { create(:vulnerability, :with_findings, :medium, project: project) }
  let_it_be_with_reload(:other_vulnerability) do
    create(:vulnerability, :with_findings, :medium, project: other_project)
  end

  let(:vulnerability_ids) { [vulnerability.to_global_id.to_s] }
  let(:mutation) do
    graphql_mutation(
      :vulnerabilities_severity_override,
      { vulnerability_ids: vulnerability_ids, severity: 'CRITICAL', comment: 'comment' },
      'vulnerabilities { id severity } errors'
    )
  end

  before do
    stub_licensed_features(security_dashboard: true)
    stub_feature_flags(hide_vulnerability_severity_override: false)
  end

  describe 'granular token authorization' do
    it_behaves_like 'authorizing granular token permissions for GraphQL', :update_vulnerability_severity do
      let(:user) { current_user }
      let(:boundary_object) { project }
      let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
    end

    context 'when a vulnerability belongs to a project the token does not cover' do
      let(:vulnerability_ids) { [vulnerability, other_vulnerability].map { |record| record.to_global_id.to_s } }
      let(:pat) do
        create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(project),
          permissions: ::Authz::PermissionGroups::Assignable
            .preferred_for_permission(:update_vulnerability_severity).name)
      end

      it 'returns an access error and changes nothing', :aggregate_failures do
        expect { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
          .to not_change { vulnerability.reload.severity }
          .and not_change { other_vulnerability.reload.severity }

        expect_graphql_errors_to_include(/requires a fine-grained personal access token/)
      end
    end
  end

  context 'when the vulnerabilities are in several projects' do
    let(:vulnerability_ids) { [vulnerability, other_vulnerability].map { |record| record.to_global_id.to_s } }

    it 'changes the severity of all of them', :aggregate_failures do
      post_graphql_mutation(mutation, current_user: current_user)

      expect(graphql_mutation_response(:vulnerabilities_severity_override)['errors']).to be_empty
      expect([vulnerability, other_vulnerability].map { |record| record.reload.severity }).to all(eq('critical'))
    end
  end
end
