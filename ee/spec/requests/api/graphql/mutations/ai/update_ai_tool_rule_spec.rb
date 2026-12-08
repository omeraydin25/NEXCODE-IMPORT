# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'UpdateAiToolRule', feature_category: :ai_agents do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be(:namespace) { create(:group) }
  let_it_be(:owner) { create(:user, owner_of: namespace) }
  let_it_be(:project) { create(:project, namespace: namespace) }

  let(:params) do
    {
      full_path: namespace.full_path,
      tool_id: 'create_issue',
      web_access: 'ASK'
    }
  end

  let(:mutation) do
    graphql_mutation(
      :update_ai_tool_rule,
      params,
      <<~GQL
        toolRule {
          webAccess
        }
        errors
      GQL
    )
  end

  before do
    ::Ai::ToolRules::Registry.instance_variable_set(:@all_tool_names, nil)
    ::Ai::ToolRules::Registry.instance_variable_set(:@catalog_tool_names, nil)
    ::Ai::ToolRules::Registry.instance_variable_set(:@action_type_for, nil)
    # Specs enable flags by default; pin the shipped fail-open background default.
    stub_feature_flags(duo_workflow_background_fail_closed: false, duo_tool_governance_relaxed_defaults: false)
  end

  subject(:request) { post_graphql_mutation(mutation, current_user: owner) }

  it 'updates the tool rule and returns no errors', :aggregate_failures do
    request

    expect(response).to have_gitlab_http_status(:success)
    expect(graphql_errors).to be_blank
    expect(graphql_data_at(:update_ai_tool_rule, :errors)).to be_empty
    expect(graphql_data_at(:update_ai_tool_rule, :tool_rule, :web_access)).to eq('ASK')
  end

  context 'with external_surface_access' do
    let(:params) { { full_path: namespace.full_path, tool_id: 'create_issue', external_surface_access: 'DENY' } }
    let(:mutation) do
      graphql_mutation(:update_ai_tool_rule, params,
        'errors toolRule { webAccess externalSurfaceAccess configuredAccess { webAccess externalSurfaceAccess } ' \
          'defaultAccess { externalSurfaceAccess } }')
    end

    it 'saves only external_surface_access and returns it', :aggregate_failures do
      request

      expect(graphql_errors).to be_blank
      expect(graphql_data_at(:update_ai_tool_rule, :tool_rule)).to eq(
        'webAccess' => 'ASK',
        'externalSurfaceAccess' => 'DENY',
        'configuredAccess' => { 'webAccess' => nil, 'externalSurfaceAccess' => 'DENY' },
        'defaultAccess' => { 'externalSurfaceAccess' => 'ASK' }
      )
      expect(::Ai::ToolRule.find_by(namespace: namespace, tool_name: 'create_issue'))
        .to have_attributes(web_access: nil, messaging_access: 'deny')
    end

    context 'when the duo_tool_governance_messaging_surface flag is disabled' do
      before do
        stub_feature_flags(duo_tool_governance_messaging_surface: false)
      end

      it 'rejects the write and saves nothing', :aggregate_failures do
        request

        expect(graphql_errors).to include(a_hash_including('message' => /externalSurfaceAccess is not available/))
        expect(::Ai::ToolRule.find_by(namespace: namespace, tool_name: 'create_issue')).to be_nil
      end
    end

    # The flag check must not reveal whether a private group exists to a user who cannot see it.
    context 'when the user cannot update the namespace' do
      let_it_be(:stranger) { create(:user) }

      def error_for(full_path)
        mutation = graphql_mutation(:update_ai_tool_rule,
          { full_path: full_path, tool_id: 'create_issue', external_surface_access: 'DENY' }, 'errors')
        post_graphql_mutation(mutation, current_user: stranger)

        graphql_errors.pluck('message')
      end

      where(:flag_enabled) { [true, false] }

      with_them do
        before do
          stub_feature_flags(duo_tool_governance_messaging_surface: flag_enabled)
        end

        it 'returns the same error for an existing private group and a missing one', :aggregate_failures do
          existing = error_for(namespace.full_path)
          missing = error_for('no-such-group-24939')

          expect(existing).to eq(missing)
          expect(existing).to include(a_string_matching(/resource that you are attempting to access does not exist/))
        end
      end
    end

    context 'when unsetting it' do
      let!(:rule) do
        create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :deny,
          messaging_access: :allow)
      end

      let(:params) do
        { full_path: namespace.full_path, tool_id: 'create_issue', unset_access_types: [:EXTERNAL_SURFACE_ACCESS] }
      end

      it 'clears it so it follows web access again', :aggregate_failures do
        request

        expect(graphql_errors).to be_blank
        expect(graphql_data_at(:update_ai_tool_rule, :tool_rule, :external_surface_access)).to eq('DENY')
        expect(rule.reload.messaging_access).to be_nil
      end

      # Clearing only falls back to Cloud access, so it can never loosen a rule.
      context 'when the duo_tool_governance_messaging_surface flag is disabled' do
        before do
          stub_feature_flags(duo_tool_governance_messaging_surface: false)
        end

        it 'still clears it', :aggregate_failures do
          request

          expect(graphql_errors).to be_blank
          expect(rule.reload.messaging_access).to be_nil
        end
      end
    end

    context 'on a project looser than the group web rule it inherits' do
      before do
        create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :deny)
      end

      let(:params) do
        { full_path: namespace.full_path, project_path: project.full_path, tool_id: 'create_issue',
          external_surface_access: 'ALLOW' }
      end

      it 'rejects it' do
        request

        expect(graphql_data_at(:update_ai_tool_rule, :errors))
          .to include(a_string_matching(/Messaging access cannot be less restrictive than the namespace rule/))
      end
    end
  end

  context 'when unsetting an access type' do
    let!(:rule) do
      create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :deny, local_access: :allow)
    end

    let(:mutation) do
      graphql_mutation(
        :update_ai_tool_rule,
        { full_path: namespace.full_path, tool_id: 'create_issue', unset_access_types: [:WEB_ACCESS] },
        'errors toolRule { configuredAccess { webAccess localAccess } defaultAccess { webAccess backgroundAccess } }'
      )
    end

    it 'clears it and returns the configured and default values', :aggregate_failures do
      request

      expect(graphql_errors).to be_blank
      expect(graphql_data_at(:update_ai_tool_rule, :tool_rule)).to eq(
        'configuredAccess' => { 'webAccess' => nil, 'localAccess' => 'ALLOW' },
        'defaultAccess' => { 'webAccess' => 'ASK', 'backgroundAccess' => 'ALLOW' }
      )
      expect(rule.reload.web_access).to be_nil
    end
  end

  context 'with a GitLab MCP server tool' do
    let(:input) { { full_path: namespace.full_path, tool_id: 'search', web_access: :DENY } }
    let(:mutation) do
      graphql_mutation(:update_ai_tool_rule, input,
        'errors toolRule { id webAccess actionType category source }')
    end

    context 'when the GitLab MCP server serves the tool' do
      before do
        mcp_tools = instance_double(::Ai::ToolRules::GovernedMcpTools, empty?: false, rulable_names: ['search'])
        allow(mcp_tools).to receive(:action_type_for).with('search').and_return(:read)
        allow(::Ai::ToolRules::GovernedMcpTools).to receive(:for).and_return(mcp_tools)
      end

      it 'saves the rule and returns every non-null field populated' do
        request

        response = graphql_mutation_response(:update_ai_tool_rule)
        expect(response['errors']).to be_empty
        expect(response['toolRule']).to include(
          'id' => 'search',
          'webAccess' => 'DENY',
          'actionType' => 'READ',
          'category' => 'MCP',
          'source' => 'MCP'
        )
      end

      it 'persists the rule with the MCP source' do
        request

        expect(::Ai::ToolRule.find_by(namespace: namespace, tool_name: 'search').tool_source).to eq('mcp')
      end
    end
  end

  context 'with a group boundary' do
    it_behaves_like 'authorizing granular token permissions for GraphQL', :update_ai_tool_rule do
      let(:user) { owner }
      let(:boundary_object) { namespace }
      let(:authz_mutation) do
        graphql_mutation(
          :update_ai_tool_rule,
          { full_path: namespace.full_path, tool_id: 'create_issue', web_access: 'ASK' },
          'errors'
        )
      end

      let(:request) { post_graphql_mutation(authz_mutation, token: { personal_access_token: pat }) }
    end
  end

  context 'with a project boundary' do
    it_behaves_like 'authorizing granular token permissions for GraphQL', :update_ai_tool_rule do
      let(:user) { owner }
      let(:boundary_object) { project }
      let(:authz_mutation) do
        graphql_mutation(
          :update_ai_tool_rule,
          {
            full_path: project.root_ancestor.full_path,
            project_path: project.full_path,
            tool_id: 'create_issue',
            web_access: 'ASK'
          },
          'errors'
        )
      end

      let(:request) { post_graphql_mutation(authz_mutation, token: { personal_access_token: pat }) }
    end
  end
end
