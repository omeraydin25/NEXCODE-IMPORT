# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'MCP granular token authorization for EE tools', feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group, developers: [user]) }
  let_it_be(:gitlab_credits) { create(:gitlab_subscription_add_on_purchase, :gitlab_credits, :self_managed) }

  let(:project_permissions) { [] }
  let(:user_permissions) { [] }
  let(:project_scopes) do
    next [] if project_permissions.empty?

    [{ boundary: ::Authz::Boundary.for(project), permissions: project_permissions }]
  end

  let(:pat) do
    create(:granular_pat,
      user: user,
      boundary: ::Authz::Boundary.for(:user),
      permissions: %i[execute_mcp_tool read_ai_catalog_item] + user_permissions,
      additional_scopes: project_scopes
    )
  end

  subject(:tool_result) do
    post api('/mcp', personal_access_token: pat),
      params: { jsonrpc: '2.0', method: 'tools/call', id: '1', params: tool_params }, as: :json

    json_response['result']
  end

  before do
    stub_application_setting(instance_level_ai_beta_features_enabled: true, duo_features_enabled: true)
  end

  shared_examples 'a user memory tool enforcing granular token permissions' do |permission|
    it 'denies a token without the user memory permission' do
      expect(tool_result['isError']).to be(true)
    end

    context 'when the token has the user memory permission' do
      let(:user_permissions) { [permission] }

      it 'runs the tool' do
        expect(tool_result['isError']).to be(false)
      end
    end
  end

  context 'with the get_user_memory tool' do
    let(:tool_params) { { name: 'get_user_memory', arguments: { project_id: project.full_path } } }

    it_behaves_like 'a user memory tool enforcing granular token permissions', :read_ai_user_memory
  end

  context 'with the save_user_memory tool' do
    let(:tool_params) do
      {
        name: 'save_user_memory',
        arguments: { project_id: project.full_path, content: 'note', version: Digest::SHA256.hexdigest('') }
      }
    end

    it_behaves_like 'a user memory tool enforcing granular token permissions', :update_ai_user_memory
  end

  context 'with the list_duo_agents_and_flows tool and include_triggers' do
    let_it_be(:consumer) do
      create(:ai_catalog_item_consumer, :child_item_consumer,
        project: project,
        item: create(:ai_catalog_flow, :with_released_version, project: project, name: 'Triggered flow'))
    end

    let_it_be(:trigger) do
      create(:ai_flow_trigger, :for_catalog_consumer, project: project, ai_catalog_item_consumer: consumer)
    end

    let(:tool_params) do
      {
        name: 'list_duo_agents_and_flows',
        arguments: { project_id: project.full_path, item_type: 'flow', include_triggers: true }
      }
    end

    let(:flow) do
      tool_result.dig('structuredContent', 'items').find { |item| item['name'] == 'Triggered flow' }
    end

    context 'when the token can read the flows but not their triggers' do
      let(:project_permissions) { %i[read_project read_ai_catalog_item_consumer] }

      it 'returns null triggers, so the flow does not look untriggered', :aggregate_failures do
        expect(tool_result['isError']).to be(false)
        expect(flow).to include('triggers' => nil)
      end
    end

    context 'when the token can also read the flow triggers' do
      let(:project_permissions) { %i[read_project read_ai_catalog_item_consumer read_ai_flow_trigger] }

      it 'returns the triggers of the flow' do
        expect(flow['triggers']).to contain_exactly(a_hash_including('id' => trigger.id))
      end
    end
  end
end
