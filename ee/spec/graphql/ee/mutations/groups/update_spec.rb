# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Groups::Update, feature_category: :groups_and_projects do
  include GraphqlHelpers
  let_it_be_with_reload(:group) { create(:group) }
  let_it_be(:current_user) { create(:user) }

  let(:params) { { full_path: group.full_path } }

  describe '#resolve' do
    using RSpec::Parameterized::TableSyntax

    include_context 'with AI features licensed'

    before do
      stub_saas_features(repositories_web_based_commit_signing: true)
      stub_licensed_features(built_in_project_templates_enabled: true)
    end

    subject(:mutation) { described_class.new(object: group, context: query_context, field: nil).resolve(**params) }

    context 'when changing group settings' do
      shared_examples 'updating the group settings' do
        it 'updates the settings' do
          expect { mutation }
            .to change { group.reload.duo_features_enabled }.to(false)
            .and change { group.lock_duo_features_enabled }.to(true)
            .and change { group.web_based_commit_signing_enabled }.to(true)
            .and change { group.ai_audit_events_storage_enabled }.to(true)
            .and change { group.lock_ai_audit_events_storage_enabled }.to(true)
            .and change { group.ai_governance_dap_dashboard_enabled }.to(true)
            .and change { group.lock_ai_governance_dap_dashboard_enabled }.to(true)
            .and change { group.ai_governance_external_agents_dashboard_enabled }.to(true)
            .and change { group.lock_ai_governance_external_agents_dashboard_enabled }.to(true)
            .and change { group.ai_governance_mcp_auditing_enabled }.to(true)
            .and change { group.lock_ai_governance_mcp_auditing_enabled }.to(true)
            .and change { group.namespace_settings.tool_approval_for_session_enabled }.to(true)
            .and change { group.namespace_settings.lock_tool_approval_for_session_enabled }.to(true)
            .and change { group.namespace_settings.built_in_project_templates_enabled }.to(false)
            .and change { group.namespace_settings.lock_built_in_project_templates_enabled }.to(true)
            .and change { group.namespace_settings.duo_auto_mode_enabled }.to(false)
            .and change { group.namespace_settings.lock_duo_auto_mode_enabled }.to(true)
        end

        it 'returns no errors' do
          expect(mutation).to eq(errors: [], group: group)
        end
      end

      shared_examples 'denying access to group' do
        it 'raises Gitlab::Graphql::Errors::ResourceNotAvailable' do
          expect { mutation }.to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable)
        end
      end

      let_it_be(:params) do
        {
          full_path: group.full_path,
          duo_features_enabled: false,
          lock_duo_features_enabled: true,
          web_based_commit_signing_enabled: true,
          ai_audit_events_storage_enabled: true,
          lock_ai_audit_events_storage_enabled: true,
          ai_governance_dap_dashboard_enabled: true,
          lock_ai_governance_dap_dashboard_enabled: true,
          ai_governance_external_agents_dashboard_enabled: true,
          lock_ai_governance_external_agents_dashboard_enabled: true,
          ai_governance_mcp_auditing_enabled: true,
          lock_ai_governance_mcp_auditing_enabled: true,
          tool_approval_for_session_enabled: true,
          lock_tool_approval_for_session_enabled: true,
          built_in_project_templates_enabled: false,
          lock_built_in_project_templates_enabled: true,
          duo_auto_mode_enabled: false,
          lock_duo_auto_mode_enabled: true
        }
      end

      where(:user_role, :shared_examples_name) do
        :owner      | 'updating the group settings'
        :maintainer | 'denying access to group'
        :developer  | 'denying access to group'
        :reporter   | 'denying access to group'
        :guest      | 'denying access to group'
        :anonymous  | 'denying access to group'
      end

      with_them do
        before do
          group.send("add_#{user_role}", current_user) unless user_role == :anonymous
        end

        it_behaves_like params[:shared_examples_name]
      end
    end

    context 'when the ai_governance_settings_page feature flag is disabled' do
      let(:params) { { full_path: group.full_path, ai_governance_mcp_auditing_enabled: true } }

      before_all do
        group.add_owner(current_user)
      end

      before do
        stub_feature_flags(ai_governance_settings_page: false)
      end

      it 'raises an error without changing the setting' do
        expect { mutation }
          .to raise_error(Gitlab::Graphql::Errors::ArgumentError, 'AI Governance sub-settings are not available.')

        expect(group.reload.ai_governance_mcp_auditing_enabled).to be(false)
      end
    end
  end
end
