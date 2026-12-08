# frozen_string_literal: true

require 'spec_helper'

RSpec.describe "Project settings update", feature_category: :dap_code_review do
  include GraphqlHelpers
  include ProjectForksHelper
  include ExclusiveLeaseHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:namespace) { create(:group) }
  let_it_be(:add_on) { create(:gitlab_subscription_add_on, :duo_pro) }
  let_it_be(:add_on_purchase) { create(:gitlab_subscription_add_on_purchase, namespace: namespace, add_on: add_on) }
  let_it_be(:duo_features_enabled) { true }
  let_it_be(:web_based_commit_signing_enabled) { true }
  let_it_be_with_reload(:project) do
    create(:project, namespace: namespace, duo_features_enabled: !duo_features_enabled,
      web_based_commit_signing_enabled: !web_based_commit_signing_enabled)
  end

  let(:duo_context_exclusion_settings) { nil }
  let(:mutation) do
    params = {
      full_path: project.full_path,
      duo_features_enabled: duo_features_enabled,
      duo_context_exclusion_settings: duo_context_exclusion_settings,
      web_based_commit_signing_enabled: web_based_commit_signing_enabled
    }.compact

    graphql_mutation(:project_settings_update, params) do
      <<-QL.strip_heredoc
        projectSettings {
          duoFeaturesEnabled
          duoContextExclusionSettings {
            exclusionRules
          }
          webBasedCommitSigningEnabled
        }
        errors
      QL
    end
  end

  context 'when updating settings' do
    before_all do
      project.add_maintainer(user)
    end

    before do
      stub_saas_features(duo_chat_on_saas: true)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', :update_project do
      let(:boundary_object) { project }
      let(:mutation) do
        graphql_mutation(:project_settings_update,
          { full_path: project.full_path, duo_features_enabled: duo_features_enabled },
          'errors')
      end

      let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
    end

    it_behaves_like 'rate limited endpoint', rate_limit_key: :namespace_update, graphql: true do
      let(:current_user) { user }

      def request
        post_graphql_mutation(mutation, current_user: user)
      end

      def request_with_second_scope
        post_graphql_mutation(mutation, current_user: create(:user, maintainer_of: project))
      end
    end

    context 'when the namespace_update_rate_limit feature flag is disabled' do
      before do
        stub_feature_flags(namespace_update_rate_limit: false)
      end

      it_behaves_like 'unthrottled endpoint', rate_limit_key: :namespace_update, graphql: true do
        def request
          post_graphql_mutation(mutation, current_user: user)
        end
      end
    end

    it 'updates the settings' do
      expect { post_graphql_mutation(mutation, current_user: user) }
        .to change {
              [
                project.reload.duo_features_enabled,
                project.reload.web_based_commit_signing_enabled
              ]
            }
        .from([!duo_features_enabled, !web_based_commit_signing_enabled])
        .to([duo_features_enabled, web_based_commit_signing_enabled])

      expect(graphql_mutation_response('projectSettingsUpdate')['projectSettings'])
        .to include({
          'duoFeaturesEnabled' => duo_features_enabled,
          'webBasedCommitSigningEnabled' => web_based_commit_signing_enabled
        })
    end

    context 'when updating duo_context_exclusion_settings' do
      let(:duo_context_exclusion_settings) { { "exclusion_rules" => ['*.txt', 'node_modules/'] } }

      it 'updates the duo context exclusion settings' do
        expect { post_graphql_mutation(mutation, current_user: user) }
          .to change { project.project_setting.reload.duo_context_exclusion_settings }
          .from({}).to(duo_context_exclusion_settings)

        expect(graphql_mutation_response('projectSettingsUpdate')['projectSettings']['duoContextExclusionSettings'])
          .to eq({ 'exclusionRules' => ['*.txt', 'node_modules/'] })
      end

      context 'when the rules are larger than 64 KiB' do
        let(:duo_context_exclusion_settings) { { "exclusion_rules" => ['a' * 64.kilobytes] } }

        it 'returns an error and keeps the stored rules' do
          expect { post_graphql_mutation(mutation, current_user: user) }
            .not_to change { project.project_setting.reload.duo_context_exclusion_settings }

          expect(graphql_mutation_response('projectSettingsUpdate')['errors'])
            .to include(a_string_including('is too large. Maximum size allowed is 64 KiB'))
        end
      end
    end

    context 'when a granular token has update_project' do
      let(:pat) do
        create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project), permissions: :update_project)
      end

      let(:settings_mutation) do
        graphql_mutation(:project_settings_update,
          {
            full_path: project.full_path,
            duo_features_enabled: duo_features_enabled,
            duo_context_exclusion_settings: { exclusion_rules: ['*.txt'] }
          },
          'projectSettings { duoFeaturesEnabled webBasedCommitSigningEnabled ' \
            'duoContextExclusionSettings { exclusionRules } } errors')
      end

      it 'returns the settings in the payload', :aggregate_failures do
        post_graphql_mutation(settings_mutation, token: { personal_access_token: pat })

        expect(graphql_errors).to be_nil
        expect(graphql_mutation_response('projectSettingsUpdate')).to include(
          'projectSettings' => {
            'duoFeaturesEnabled' => duo_features_enabled,
            'webBasedCommitSigningEnabled' => !web_based_commit_signing_enabled,
            'duoContextExclusionSettings' => { 'exclusionRules' => ['*.txt'] }
          },
          'errors' => []
        )
      end
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :update_project do
      let(:boundary_object) { project }
      let(:parent_data_path) { %i[project_settings_update project_settings] }
      let(:field_data_path) { %i[project_settings_update project_settings project] }
      let(:project_mutation) do
        graphql_mutation(:project_settings_update,
          { full_path: project.full_path, duo_features_enabled: duo_features_enabled },
          'projectSettings { duoFeaturesEnabled project { id } } errors')
      end

      let(:request) { post_graphql_mutation(project_mutation, token: { personal_access_token: pat }) }
    end

    context 'when updating only web_based_commit_signing_enabled' do
      let(:duo_features_enabled) { nil }
      let(:web_based_commit_signing_mutation) do
        graphql_mutation(:project_settings_update, {
          full_path: project.full_path,
          web_based_commit_signing_enabled: web_based_commit_signing_enabled
        }) do
          <<-QL.strip_heredoc
            projectSettings {
              webBasedCommitSigningEnabled
            }
            errors
          QL
        end
      end

      before do
        stub_saas_features(repositories_web_based_commit_signing: true)
      end

      it 'updates web_based_commit_signing_enabled without duo_chat_on_saas feature' do
        expect { post_graphql_mutation(web_based_commit_signing_mutation, current_user: user) }
          .to change { project.reload.web_based_commit_signing_enabled }
          .from(!web_based_commit_signing_enabled)
          .to(web_based_commit_signing_enabled)

        expect(graphql_mutation_response('projectSettingsUpdate')['projectSettings'])
          .to include({
            'webBasedCommitSigningEnabled' => web_based_commit_signing_enabled
          })
      end
    end

    context 'when updating only ai_audit_events_storage_enabled' do
      let_it_be(:owner) { create(:user) }
      let(:duo_features_enabled) { nil }
      let(:ai_audit_mutation) do
        graphql_mutation(:project_settings_update, {
          full_path: project.full_path,
          ai_audit_events_storage_enabled: true
        }) do
          <<-QL.strip_heredoc
            projectSettings {
              aiAuditEventsStorageEnabled
            }
            errors
          QL
        end
      end

      before_all do
        project.add_owner(owner)
      end

      it 'updates ai_audit_events_storage_enabled as an owner' do
        expect { post_graphql_mutation(ai_audit_mutation, current_user: owner) }
          .to change { project.reload.ai_audit_events_storage_enabled }
          .from(false).to(true)

        expect(graphql_mutation_response('projectSettingsUpdate')['projectSettings'])
          .to include({ 'aiAuditEventsStorageEnabled' => true })
      end

      it 'denies a maintainer' do
        expect { post_graphql_mutation(ai_audit_mutation, current_user: user) }
          .not_to change { project.reload.ai_audit_events_storage_enabled }

        expect(graphql_errors).to include(
          a_hash_including('message' => ::Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR)
        )
      end

      it 'allows a security manager' do
        security_manager = create(:user)
        project.add_member(security_manager, Gitlab::Access::SECURITY_MANAGER)

        expect { post_graphql_mutation(ai_audit_mutation, current_user: security_manager) }
          .to change { project.reload.ai_audit_events_storage_enabled }
          .from(false).to(true)
      end
    end

    context 'when updating only the AI Governance sub-settings' do
      let_it_be(:owner) { create(:user) }
      let_it_be(:security_manager) { create(:user) }
      let(:duo_features_enabled) { nil }
      let(:sub_settings) do
        {
          ai_governance_dap_dashboard_enabled: true,
          ai_governance_external_agents_dashboard_enabled: true,
          ai_governance_mcp_auditing_enabled: true
        }
      end

      let(:sub_settings_mutation) do
        graphql_mutation(:project_settings_update, { full_path: project.full_path, **sub_settings }) do
          <<-QL.strip_heredoc
            projectSettings {
              aiGovernanceDapDashboardEnabled
              aiGovernanceExternalAgentsDashboardEnabled
              aiGovernanceMcpAuditingEnabled
            }
            errors
          QL
        end
      end

      let(:stored_sub_settings) { -> { project.reload.project_setting.slice(*sub_settings.keys).symbolize_keys } }

      before_all do
        project.add_owner(owner)
        project.add_member(security_manager, Gitlab::Access::SECURITY_MANAGER)
      end

      it 'updates the settings as an owner' do
        expect { post_graphql_mutation(sub_settings_mutation, current_user: owner) }
          .to change { stored_sub_settings.call }.to(sub_settings)

        expect(graphql_mutation_response('projectSettingsUpdate')['projectSettings']).to eq(
          'aiGovernanceDapDashboardEnabled' => true,
          'aiGovernanceExternalAgentsDashboardEnabled' => true,
          'aiGovernanceMcpAuditingEnabled' => true
        )
      end

      it 'denies a maintainer' do
        expect { post_graphql_mutation(sub_settings_mutation, current_user: user) }
          .not_to change { stored_sub_settings.call }

        expect(graphql_errors).to include(
          a_hash_including('message' => ::Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR)
        )
      end

      it 'allows a security manager' do
        expect { post_graphql_mutation(sub_settings_mutation, current_user: security_manager) }
          .to change { stored_sub_settings.call }.to(sub_settings)
      end

      it 'allows a security manager to update them together with AI audit events storage' do
        storage_mutation = graphql_mutation(:project_settings_update, {
          full_path: project.full_path, ai_governance_mcp_auditing_enabled: true, ai_audit_events_storage_enabled: true
        }) { 'errors' }

        expect { post_graphql_mutation(storage_mutation, current_user: security_manager) }
          .to change { project.reload.project_setting.ai_governance_mcp_auditing_enabled }.to(true)
          .and change { project.project_setting.ai_audit_events_storage_enabled }.to(true)
      end

      it 'denies a security manager who also sends a setting outside AI audit events storage' do
        mixed_mutation = graphql_mutation(:project_settings_update, {
          full_path: project.full_path, ai_governance_mcp_auditing_enabled: true, duo_features_enabled: false
        }) { 'errors' }

        expect { post_graphql_mutation(mixed_mutation, current_user: security_manager) }
          .not_to change { stored_sub_settings.call }

        expect(graphql_errors).to include(
          a_hash_including('message' => ::Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR)
        )
      end

      context 'when the ai_governance_settings_page feature flag is disabled' do
        before do
          stub_feature_flags(ai_governance_settings_page: false)
        end

        it 'returns an error without changing the settings' do
          expect { post_graphql_mutation(sub_settings_mutation, current_user: owner) }
            .not_to change { stored_sub_settings.call }

          expect(graphql_errors).to include(
            a_hash_including('message' => 'AI Governance sub-settings are not available.')
          )
        end
      end
    end

    context 'when no arguments are provided' do
      let(:duo_features_enabled) { nil }
      let(:empty_mutation) do
        graphql_mutation(:project_settings_update, { full_path: project.full_path }) do
          <<-QL.strip_heredoc
            projectSettings {
              duoFeaturesEnabled
            }
            errors
          QL
        end
      end

      it 'returns an error' do
        post_graphql_mutation(empty_mutation, current_user: user)

        expect(graphql_errors).to include(a_hash_including(
          'message' => 'Must provide at least one argument'
        ))
      end
    end

    context 'when the project full path does not exist' do
      let(:invalid_mutation) do
        graphql_mutation(:project_settings_update, {
          full_path: 'non/existent/path',
          duo_features_enabled: duo_features_enabled
        }, 'errors')
      end

      it 'returns a graceful resource-not-available error instead of a stack trace' do
        post_graphql_mutation(invalid_mutation, current_user: user)

        expect(response).to have_gitlab_http_status(:success)
        expect_graphql_errors_to_include(
          "The resource that you are attempting to access does not exist " \
            "or you don't have permission to perform this action"
        )
      end
    end
  end
end
