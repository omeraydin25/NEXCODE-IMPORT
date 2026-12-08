# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'getting AI flow triggers with a granular token', :with_current_organization,
  feature_category: :ai_catalog_curation do
  include_context 'with scheduled triggers available'

  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group, developers: user) }
  let_it_be(:triggers) { create_list(:ai_flow_trigger, 2, project: project) }
  let_it_be(:subscription_purchase) { create(:gitlab_subscription_add_on_purchase, :duo_core, :self_managed) }

  let(:query) do
    graphql_query_for(:project, { full_path: project.full_path }, query_nodes(:ai_flow_triggers, 'id description'))
  end

  let(:nodes) { graphql_data_at(:project, :ai_flow_triggers, :nodes) }
  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

  before do
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
    ::Ai::Setting.for_organization(current_organization).update!(duo_core_features_enabled: true)
    stub_ee_application_setting(duo_features_enabled: true)
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_project, :read_ai_flow_trigger] do
    let(:boundary_object) { project }
  end

  context 'with a granular token on the project' do
    let(:pat) do
      create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project), permissions: permissions)
    end

    context 'when the token can read flow triggers' do
      let(:permissions) { %w[read_project read_ai_flow_trigger] }

      it 'returns the flow triggers' do
        request

        expect(nodes).to match_array(triggers.map { |trigger| a_graphql_entity_for(trigger, :description) })
      end
    end

    context 'when the token cannot read flow triggers' do
      let(:permissions) { %w[read_project] }

      it 'does not return the flow triggers' do
        request

        expect(nodes).to be_blank
      end
    end

    context 'when querying the run stats of the connection' do
      let(:query) do
        graphql_query_for(:project, { full_path: project.full_path },
          query_graphql_field(:ai_flow_triggers, {}, 'runStats { totalRuns }'))
      end

      let(:run_stats) { graphql_data_at(:project, :ai_flow_triggers, :run_stats) }

      context 'when the token can read flow triggers' do
        let(:permissions) { %w[read_project read_ai_flow_trigger] }

        it 'returns the run stats' do
          request

          expect(run_stats).to eq('totalRuns' => 0)
        end
      end

      context 'when the token cannot read flow triggers' do
        let(:permissions) { %w[read_project] }

        it 'does not return the run stats' do
          request

          expect(run_stats).to be_nil
        end
      end
    end
  end
end
