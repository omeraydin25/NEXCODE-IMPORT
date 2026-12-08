# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Updating an AI Feature setting', feature_category: :"self-hosted_models" do
  include GraphqlHelpers

  include_context 'with mocked ::Ai::ModelSelection::FetchModelDefinitionsService'

  let_it_be(:current_user) { create(:admin) }
  let_it_be(:self_hosted_model) { create(:ai_self_hosted_model, model: :gpt) }
  let_it_be(:feature_setting) { create(:ai_feature_setting, provider: :vendored, self_hosted_model: nil) }
  let_it_be(:license) { create(:license, plan: License::ULTIMATE_PLAN) }
  let_it_be(:add_on_purchase) { create(:gitlab_subscription_add_on_purchase, :duo_enterprise, :active, :self_managed) }

  let(:mutation_name) { :ai_feature_setting_update }
  let(:mutation_params) do
    {
      features: ['CODE_GENERATIONS'],
      provider: 'VENDORED'
    }
  end

  let(:mutation) { graphql_mutation(mutation_name, mutation_params) }

  subject(:request) { post_graphql_mutation(mutation, current_user: current_user) }

  describe '#resolve' do
    shared_examples 'performs the right self-hosted DAP authorization' do
      it 'performs the right authorization check' do
        allow(Ability).to receive(:allowed?).and_call_original
        expect(Ability).to receive(:allowed?).with(current_user, :update_dap_self_hosted_model)

        request
      end
    end

    shared_examples 'performs the right instance model selection authorization' do
      it 'performs the right authorization check' do
        allow(Ability).to receive(:allowed?).and_call_original
        expect(Ability).to receive(:allowed?).with(current_user, :update_model_selection)

        request
      end
    end

    context 'when the user does not have write access (cannot update self-hosted models or model selection)' do
      let(:current_user) { create(:user) }

      it_behaves_like 'performs the right authorization', :update_ai_feature_setting

      it 'returns an error about missing permission' do
        request

        error_message = "The resource that you are attempting to access does not exist or " \
          "you don't have permission to perform this action"

        expect(graphql_errors).to be_present
        expect(graphql_errors.pluck('message')).to include(error_message)
      end
    end

    context 'when the user can only update model selection' do
      before do
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(current_user, :read_ai_self_hosted_model).and_return(false)
      end

      context 'when attempting to update gitlab managed model feature settings' do
        let(:mutation_params) do
          {
            features: ['DUO_CHAT'],
            provider: 'VENDORED',
            offered_model_ref: 'claude-sonnet'
          }
        end

        it_behaves_like 'performs the right instance model selection authorization'

        it 'successfully updates the feature settings' do
          request

          result = json_response['data']['aiFeatureSettingUpdate']
          expect(result['errors']).to eq([])
          expect(result['aiFeatureSettings']).not_to be_empty
        end
      end

      context 'when attempting to update self-hosted model feature settings' do
        let(:self_hosted_model_id) { self_hosted_model.to_global_id.to_s }
        let(:mutation_params) do
          {
            features: ['CODE_GENERATIONS'],
            provider: 'SELF_HOSTED',
            ai_self_hosted_model_id: self_hosted_model_id
          }
        end

        it_behaves_like 'performs the right authorization', :update_ai_feature_setting

        it 'returns an error about missing permission' do
          request

          expect(graphql_errors).to be_present
          expect(graphql_errors.pluck('message')).to include(
            "You don't have permission to update the setting ai_self_hosted_model_id."
          )
        end
      end

      context 'for self-hosted DAP' do
        let(:self_hosted_model_id) { self_hosted_model.to_global_id.to_s }
        let(:mutation_params) do
          {
            features: %w[DUO_AGENT_PLATFORM DUO_AGENT_PLATFORM_AGENTIC_CHAT],
            provider: 'SELF_HOSTED',
            ai_self_hosted_model_id: self_hosted_model_id
          }
        end

        before do
          allow(Ability).to receive(:allowed?).and_call_original
          allow(Ability).to receive(:allowed?).with(current_user, :update_dap_self_hosted_model).and_return(false)
        end

        it_behaves_like 'performs the right self-hosted DAP authorization'

        it 'returns an error about the missing permission' do
          request

          expect(graphql_errors).to be_present
          expect(graphql_errors.pluck('message')).to match_array(
            "You don't have permission to update the setting ai_self_hosted_model_id."
          )
        end
      end

      context "for gitlab managed models" do
        let(:self_hosted_model_id) { self_hosted_model.to_global_id.to_s }
        let(:mutation_params) do
          {
            features: ['CODE_GENERATIONS'],
            provider: 'VENDORED',
            offered_model_ref: 'claude_3_5_sonnet_20240620'
          }
        end

        before do
          allow(Ability).to receive(:allowed?).and_call_original
          allow(Ability).to receive(:allowed?).with(current_user, :update_model_selection)
          request
        end

        it 'returns an error about the missing permission' do
          request

          expect(graphql_errors).to be_present
          expect(graphql_errors.pluck('message')).to match_array(
            "You don't have permission to update the setting offered_model_ref."
          )
        end
      end
    end

    context 'when the user can read but not update model selection' do
      before do
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(current_user, :update_model_selection).and_return(false)
      end

      context 'when attempting to update gitlab managed model feature settings' do
        let(:mutation_params) do
          {
            features: ['DUO_CHAT'],
            provider: 'VENDORED',
            offered_model_ref: 'claude-sonnet'
          }
        end

        it 'returns an error about the missing permission' do
          request

          expect(graphql_errors.pluck('message')).to contain_exactly(
            "You don't have permission to update the setting offered_model_ref."
          )
        end
      end

      context 'when updating self-hosted model feature settings' do
        let(:mutation_params) do
          {
            features: ['DUO_CHAT'],
            provider: 'SELF_HOSTED',
            ai_self_hosted_model_id: self_hosted_model.to_global_id.to_s
          }
        end

        let(:mutation) do
          graphql_mutation(
            mutation_name, mutation_params, 'aiFeatureSettings { validGitlabModels { nodes { ref } } } errors'
          )
        end

        it 'returns the valid GitLab-managed models' do
          request

          result = json_response['data']['aiFeatureSettingUpdate']

          expect(result['errors']).to eq([])
          expect(result['aiFeatureSettings'].first['validGitlabModels']['nodes']).not_to be_empty
        end
      end
    end

    context 'when the user has write access (can update both self-hosted models and model selection)' do
      context 'when updating a GitLab-managed model' do
        let(:mutation_params) do
          {
            features: ['DUO_CHAT'],
            provider: 'VENDORED',
            offered_model_ref: 'claude-sonnet'
          }
        end

        it_behaves_like 'performs the right instance model selection authorization'
      end

      it_behaves_like 'performs the right authorization', :update_ai_feature_setting

      context 'when there are ActiveRecord validation errors' do
        let(:mutation_params) do
          {
            features: ['CODE_GENERATIONS'],
            provider: 'SELF_HOSTED'
          }
        end

        it 'returns an error' do
          request
          result = json_response['data']['aiFeatureSettingUpdate']
          expect(result['aiFeatureSettings']).to eq([])
          expect(result['errors']).to eq(["Self hosted model can't be blank"])
        end

        it 'does not update the AI feature setting' do
          request
          expect(feature_setting.reload.provider).to eq("vendored")
        end
      end

      context 'when features array is empty' do
        let(:mutation_params) do
          {
            features: [],
            provider: 'VENDORED'
          }
        end

        it 'returns an error message' do
          request
          result = json_response['data']['aiFeatureSettingUpdate']

          expect(result['aiFeatureSettings']).to eq([])
          expect(result['errors']).to eq(['At least one feature is required'])
        end
      end

      context 'when the features array contains duplicates' do
        let(:mutation_params) do
          {
            features: %w[DUO_CHAT DUO_CHAT CODE_GENERATIONS],
            provider: 'VENDORED',
            offered_model_ref: 'claude-sonnet'
          }
        end

        it 'rejects the request without updating or creating any feature settings', :aggregate_failures do
          expect(Gitlab::Audit::Auditor).not_to receive(:audit)

          expect { request }
            .to not_change { ::Ai::ModelSelection::InstanceModelSelectionFeatureSetting.count }
            .and not_change { ::Ai::FeatureSetting.count }

          result = json_response['data']['aiFeatureSettingUpdate']

          expect(result['aiFeatureSettings']).to eq([])
          expect(result['errors']).to eq(['Features must not contain duplicates'])
        end
      end

      context 'when the model catalog cannot be fetched' do
        let(:model_definitions_service_response) { error_model_definitions_service_response }

        context 'for GitLab-managed models' do
          let(:mutation_params) do
            {
              features: %w[DUO_CHAT CODE_GENERATIONS],
              provider: 'VENDORED',
              offered_model_ref: 'claude-sonnet'
            }
          end

          it 'returns the error once without updating or creating any feature settings', :aggregate_failures do
            expect(Gitlab::Audit::Auditor).not_to receive(:audit)

            expect { request }
              .to not_change { ::Ai::ModelSelection::InstanceModelSelectionFeatureSetting.count }
              .and not_change { ::Ai::FeatureSetting.count }

            result = json_response['data']['aiFeatureSettingUpdate']

            expect(result['aiFeatureSettings']).to eq([])
            expect(result['errors']).to eq(['Something went wrong'])
          end
        end

        context 'for self-hosted models' do
          let(:mutation_params) do
            {
              features: ['CODE_GENERATIONS'],
              provider: 'SELF_HOSTED',
              ai_self_hosted_model_id: self_hosted_model.to_global_id.to_s
            }
          end

          it 'still updates the feature settings', :aggregate_failures do
            request

            result = json_response['data']['aiFeatureSettingUpdate']

            expect(result['errors']).to eq([])
            expect(feature_setting.reload.provider).to eq('self_hosted')
          end
        end
      end

      context 'when updating more than one GitLab-managed model feature setting' do
        let(:mutation_params) do
          {
            features: %w[DUO_CHAT CODE_COMPLETIONS],
            provider: 'VENDORED',
            offered_model_ref: 'gpt-4'
          }
        end

        it 'fetches the model catalog once', :aggregate_failures do
          expect(::Ai::ModelSelection::ModelDefinitions).to receive(:fetch).once.and_call_original

          request

          result = json_response['data']['aiFeatureSettingUpdate']

          expect(result['errors']).to eq([])
          expect(result['aiFeatureSettings'].length).to eq(2)
        end
      end

      context 'when the GitLab-managed model selection is unchanged' do
        let(:mutation_params) do
          {
            features: ['DUO_CHAT'],
            provider: 'VENDORED',
            offered_model_ref: 'claude-sonnet'
          }
        end

        let!(:existing_setting) do
          create(:instance_model_selection_feature_setting, feature: :duo_chat, offered_model_ref: 'claude-sonnet',
            model_definitions: fetch_model_definitions_example)
        end

        let!(:existing_feature_setting) do
          create(:ai_feature_setting, feature: :duo_chat, provider: :vendored, self_hosted_model: nil)
        end

        it 'does not save or audit the feature settings again', :aggregate_failures do
          expect(Gitlab::Audit::Auditor).not_to receive(:audit)

          expect { request }
            .to not_change { existing_setting.reload.updated_at }
            .and not_change { existing_feature_setting.reload.updated_at }
        end

        it 'returns the unchanged feature setting with its selected model', :aggregate_failures do
          request

          result = json_response['data']['aiFeatureSettingUpdate']

          expect(result['errors']).to eq([])
          expect(result['aiFeatureSettings']).to contain_exactly(
            a_hash_including(
              'feature' => 'duo_chat',
              'provider' => 'vendored',
              'gitlabModel' => a_hash_including('ref' => 'claude-sonnet')
            )
          )
        end
      end

      context 'when there are no errors' do
        context 'for self-hosted' do
          let(:self_hosted_model_id) { self_hosted_model.to_global_id.to_s }
          let(:mutation_params) do
            {
              features: %w[CODE_GENERATIONS DUO_CHAT],
              provider: 'SELF_HOSTED',
              ai_self_hosted_model_id: self_hosted_model_id
            }
          end

          context 'when the feature setting exists' do
            before do
              create(:ai_feature_setting, feature: 'duo_chat', provider: :vendored, self_hosted_model: nil)
            end

            it 'updates the feature settings correctly' do
              expect { request }.not_to change { ::Ai::FeatureSetting.count }
              expect(response).to have_gitlab_http_status(:success)

              feature_settings = ::Ai::FeatureSetting.where(feature: %w[code_generations duo_chat]).order(:feature)

              expect(feature_settings.count).to eq(2)

              feature_settings.each do |setting|
                expect(setting.reload.provider).to eq('self_hosted')
                expect(setting.reload.self_hosted_model.to_global_id.to_s).to eq(self_hosted_model_id)
              end
            end

            it 'returns a success response' do
              request

              result = json_response['data']['aiFeatureSettingUpdate']
              feature_settings_payload = result['aiFeatureSettings']

              expect(result['errors']).to eq([])
              expect(feature_settings_payload.length).to eq(2)
              expect(feature_settings_payload.first['feature']).to eq(feature_setting.feature)
              expect(feature_settings_payload.first['provider']).to eq(feature_setting.reload.provider)
              expect(feature_settings_payload.first['selfHostedModel']['id']).to eq(self_hosted_model_id)
            end

            it 'returns gitlab model information' do
              request

              result = json_response['data']['aiFeatureSettingUpdate']
              feature_setting_response = result['aiFeatureSettings'][1]

              expect(feature_setting_response['defaultGitlabModel']).to eq(
                {
                  'name' => 'Claude Sonnet',
                  'ref' => 'claude-sonnet',
                  'modelProvider' => 'Anthropic',
                  'modelDescription' => 'Fast, cost-effective responses.',
                  'costIndicator' => '$$$',
                  'requiresPaidCredits' => false,
                  'effortLevels' => %w[low medium high]
                }
              )
            end
          end
        end

        context 'for GitLab-managed models' do
          let(:mutation_params) do
            {
              features: ['DUO_CHAT'],
              provider: 'VENDORED',
              offered_model_ref: 'claude-sonnet'
            }
          end

          it 'successfully updates the feature settings without errors' do
            request

            result = json_response['data']['aiFeatureSettingUpdate']
            expect(result['errors']).to eq([])
            expect(result['aiFeatureSettings']).not_to be_empty
          end

          it_behaves_like 'authorizing granular token permissions for GraphQL', :update_ai_feature_setting do
            let(:user) { current_user }
            let(:boundary_object) { :instance }
            let(:authz_mutation) { graphql_mutation(mutation_name, mutation_params, 'errors') }
            let(:request) { post_graphql_mutation(authz_mutation, token: { personal_access_token: pat }) }
          end

          context 'with a granular token' do
            let(:settings_mutation) do
              graphql_mutation(mutation_name, mutation_params, 'errors aiFeatureSettings { feature }')
            end

            let(:settings_response) { graphql_mutation_response(mutation_name) }

            it 'returns the feature settings to a token that can also read them', :aggregate_failures do
              pat = create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(:instance),
                permissions: %i[update_duo_setting read_duo_setting])

              post_graphql_mutation(settings_mutation, token: { personal_access_token: pat })

              expect_graphql_errors_to_be_empty
              expect(settings_response['aiFeatureSettings'].pluck('feature')).to eq(['duo_chat'])
            end

            it 'does not return the feature settings to a token that can only update them', :aggregate_failures do
              pat = create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(:instance),
                permissions: :update_duo_setting)

              post_graphql_mutation(settings_mutation, token: { personal_access_token: pat })

              expect(graphql_errors).to be_present
              expect(settings_response).to be_nil
            end
          end
        end

        context 'for self-hosted DAP feature settings' do
          let(:self_hosted_model_id) { self_hosted_model.to_global_id.to_s }
          let(:mutation_params) do
            {
              features: %w[DUO_AGENT_PLATFORM DUO_AGENT_PLATFORM_AGENTIC_CHAT DUO_CHAT],
              provider: 'SELF_HOSTED',
              ai_self_hosted_model_id: self_hosted_model_id
            }
          end

          before do
            allow(Ability).to receive(:allowed?).and_call_original
            allow(Ability).to receive(:allowed?).with(current_user,
              :update_dap_self_hosted_model).and_return(true)
          end

          it_behaves_like 'performs the right self-hosted DAP authorization'

          it 'successfully updates the feature settings without errors' do
            request

            result = json_response['data']['aiFeatureSettingUpdate']
            expect(result['errors']).to eq([])
            expect(result['aiFeatureSettings']).not_to be_empty
          end
        end
      end
    end
  end
end
