# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::Automate::IntegrationsController, feature_category: :ai_governance do
  let_it_be(:group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: group) }
  let_it_be(:owner) { create(:user, owner_of: group) }
  let_it_be(:developer) { create(:user, developer_of: group) }
  let_it_be(:auditor) { create(:user, :auditor) }

  let(:user) { owner }

  subject(:get_index) { get group_automate_integrations_path(group) }

  before do
    sign_in(user)
  end

  def current_sidebar_item_ids
    sidebar = Nokogiri::HTML(response.body).at_css('.js-super-sidebar')
    menus = Gitlab::Json::SafeParser.parse(sidebar['data-sidebar'])['current_menu_items']

    menus.flat_map { |menu| menu.fetch('items', []) }.select { |item| item['is_active'] }.pluck('id')
  end

  describe 'GET index' do
    it 'marks AI > Integrations, not Settings > Integrations, as the current page', :aggregate_failures do
      get_index

      expect(current_sidebar_item_ids).to include('ai_integrations')
      expect(current_sidebar_item_ids).not_to include('integrations')
    end

    it 'renders the integrations page for a group owner', :aggregate_failures do
      get_index

      expect(response).to have_gitlab_http_status(:ok)
      expect(response.body).to have_css('#js-ai-integrations[data-can-manage="true"]')
      expect(response.body).to have_css(
        "#js-ai-integrations[data-key-page-path='#{group_automate_integrations_anthropic_compliance_path(group)}']"
      )
    end

    context 'when the user can read the audit log' do
      before do
        stub_licensed_features(group_level_compliance_dashboard: true)
      end

      it 'links View log to the audit log tab' do
        get_index

        audit_log_path = group_automate_governance_path(group, tab: 'agent-artifacts')

        expect(response.body).to have_css("#js-ai-integrations[data-audit-events-path='#{audit_log_path}']")
      end
    end

    context 'when the user cannot read the audit log' do
      before do
        stub_licensed_features(group_level_compliance_dashboard: false)
      end

      it 'passes no audit log path' do
        get_index

        expect(response.body).to have_css('#js-ai-integrations[data-audit-events-path=""]')
      end
    end

    context 'when the user can read but not manage the integration' do
      let(:user) { auditor }

      it 'renders the page without management', :aggregate_failures do
        get_index

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).to have_css('#js-ai-integrations[data-can-manage="false"]')
      end
    end

    context 'when the group is archived' do
      before do
        Group.find(group.id).namespace_settings.update!(archived: true)
      end

      it 'renders the page without management', :aggregate_failures do
        get_index

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).to have_css('#js-ai-integrations[data-can-manage="false"]')
      end
    end

    context 'when the user cannot read the integration' do
      let(:user) { developer }

      it 'returns not found' do
        get_index

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when the claude_code_compliance_api_ingestion feature flag is disabled' do
      before do
        stub_feature_flags(claude_code_compliance_api_ingestion: false)
      end

      it 'returns not found' do
        get_index

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when the group is a subgroup' do
      it 'returns not found' do
        get group_automate_integrations_path(subgroup)

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end

  describe 'GET settings integrations' do
    it 'marks Settings > Integrations, not AI > Integrations, as the current page', :aggregate_failures do
      get group_settings_integrations_path(group)

      expect(response).to have_gitlab_http_status(:ok)
      expect(current_sidebar_item_ids).to include('integrations')
      expect(current_sidebar_item_ids).not_to include('ai_integrations')
    end
  end

  describe 'GET anthropic_compliance' do
    subject(:get_key_page) { get group_automate_integrations_anthropic_compliance_path(group) }

    it 'marks AI > Integrations, not Settings > Integrations, as the current page', :aggregate_failures do
      get_key_page

      expect(current_sidebar_item_ids).to include('ai_integrations')
      expect(current_sidebar_item_ids).not_to include('integrations')
    end

    it 'renders the key page for a group owner', :aggregate_failures do
      get_key_page

      expect(response).to have_gitlab_http_status(:ok)
      expect(response.body).to have_css(
        "#js-anthropic-compliance-key[data-integrations-path='#{group_automate_integrations_path(group)}']"
      )
    end

    context 'when the user can read but not manage the integration' do
      let(:user) { auditor }

      it 'returns not found' do
        get_key_page

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when the group is archived' do
      before do
        Group.find(group.id).namespace_settings.update!(archived: true)
      end

      it 'returns not found' do
        get_key_page

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when the user cannot read the integration' do
      let(:user) { developer }

      it 'returns not found' do
        get_key_page

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when the claude_code_compliance_api_ingestion feature flag is disabled' do
      before do
        stub_feature_flags(claude_code_compliance_api_ingestion: false)
      end

      it 'returns not found' do
        get_key_page

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when the group is a subgroup' do
      it 'returns not found' do
        get group_automate_integrations_anthropic_compliance_path(subgroup)

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end
end
