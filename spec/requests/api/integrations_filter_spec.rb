# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Integrations, 'filter parameter', feature_category: :integrations do
  let_it_be(:user) { create(:user) }
  let_it_be(:root_group) { create(:group) }
  let_it_be_with_reload(:group) { create(:group, parent: root_group, owners: [user]) }
  let_it_be_with_reload(:project) { create(:project, group: group, owners: [user]) }

  let(:filter) do
    {
      'merge_request' => {
        'type' => 'group',
        'match' => 'all',
        'rules' => [
          { 'field' => 'object_attributes.action', 'operator' => 'in', 'value' => %w[approved merge] },
          {
            'type' => 'group',
            'match' => 'any',
            'rules' => [
              { 'field' => 'user.username', 'operator' => 'eq', 'value' => 'alice' },
              { 'field' => 'object_attributes.target_branch', 'operator' => 'eq', 'value' => 'main' }
            ]
          }
        ]
      }
    }
  end

  let(:invalid_filter) do
    { 'push' => { 'rules' => [{ 'field' => 'user.username', 'operator' => 'eq', 'value' => 'alice' }] } }
  end

  def put_integration(path, params)
    put api(path, user), params: params.to_json, headers: { 'CONTENT_TYPE' => 'application/json' }
  end

  shared_examples 'a filterable integration endpoint' do
    let(:params) { { webhook: 'https://hook.example.com', filter: filter } }

    it 'stores the nested filter unchanged and exposes it' do
      put_integration(path, params)

      expect(response).to have_gitlab_http_status(:ok)
      expect(integration.reload.filter).to eq(filter)
      expect(json_response['filter']).to eq(filter)
    end

    it 'rejects a filter that is not allowed for the scope' do
      put_integration(path, params.merge(filter: invalid_filter))

      expect(response).to have_gitlab_http_status(:bad_request)
      expect(integration.reload.filter).to eq({})
    end

    it 'clears an existing filter for a null filter' do
      integration.update!(filter: filter)

      put_integration(path, params.merge(filter: nil))

      expect(response).to have_gitlab_http_status(:ok)
      expect(integration.reload.filter).to eq({})
    end

    it 'clears an existing filter with an empty object' do
      integration.update!(filter: filter)

      put_integration(path, params.merge(filter: {}))

      expect(response).to have_gitlab_http_status(:ok)
      expect(integration.reload.filter).to eq({})
    end

    context 'when the feature flag is enabled only for the root group' do
      before do
        stub_feature_flags(finer_filters_for_integrations: false)
        stub_feature_flags(finer_filters_for_integrations: root_group)
      end

      it 'accepts the filter' do
        put_integration(path, params)

        expect(response).to have_gitlab_http_status(:ok)
        expect(integration.reload.filter).to eq(filter)
      end
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(finer_filters_for_integrations: false)
      end

      it 'ignores the filter parameter and does not expose the field' do
        put_integration(path, params)

        expect(response).to have_gitlab_http_status(:ok)
        expect(integration.reload.filter).to eq({})
        expect(json_response).not_to have_key('filter')
      end
    end
  end

  context 'with a project integration' do
    let_it_be_with_reload(:integration) { create(:integrations_slack, project: project) }

    let(:path) { "/projects/#{project.id}/integrations/slack" }

    it_behaves_like 'a filterable integration endpoint'
  end

  context 'with a group integration' do
    let_it_be_with_reload(:integration) { create(:integrations_slack, :group, group: group, project: nil) }

    let(:path) { "/groups/#{group.id}/integrations/slack" }

    it_behaves_like 'a filterable integration endpoint'
  end

  context 'with an integration that is not a chat notification' do
    let_it_be_with_reload(:integration) { create(:mattermost_slash_commands_integration, project: project) }

    let(:path) { "/projects/#{project.id}/integrations/mattermost-slash-commands" }

    it 'ignores the filter parameter and does not expose the field' do
      put_integration(path, { token: 'secrettoken', filter: filter })

      expect(response).to have_gitlab_http_status(:ok)
      expect(integration.reload.filter).to eq({})
      expect(json_response).not_to have_key('filter')
    end
  end
end
