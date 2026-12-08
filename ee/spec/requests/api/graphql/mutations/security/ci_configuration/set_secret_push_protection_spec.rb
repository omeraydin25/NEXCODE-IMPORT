# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'SetSecretPushProtection', feature_category: :secret_detection do
  include GraphqlHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:current_user) { create(:user, maintainer_of: project) }

  let(:variables) { { namespace_path: project.full_path, enable: true } }
  let(:mutation) { graphql_mutation(:set_secret_push_protection, variables) }
  let(:mutation_response) { graphql_mutation_response(:setSecretPushProtection) }

  context 'when authorized' do
    before do
      stub_licensed_features(secret_push_protection: true)
    end

    it 'enables secret push protection' do
      post_graphql_mutation(mutation, current_user: current_user)

      expect(response).to have_gitlab_http_status(:success)
      expect(mutation_response['errors']).to be_empty
      expect(mutation_response['secretPushProtectionEnabled']).to be(true)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', :update_security_setting do
      let(:user) { current_user }
      let(:boundary_object) { project }
      let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
    end

    context 'with a settings change policy on secret_push_protection_enabled',
      feature_category: :security_policy_management do
      include_context 'with a settings change policy on secret_push_protection_enabled'

      let_it_be(:gated_user) { create(:user, maintainer_of: gated_project) }

      let(:variables) { { namespace_path: gated_project.full_path, enable: true } }

      before do
        stub_violation
      end

      it 'refuses a non-compliant change, naming the policy', :aggregate_failures do
        post_graphql_mutation(mutation, current_user: gated_user)

        expect(mutation_response['errors'].sole)
          .to eq("The setting secret_push_protection_enabled is locked by the policy 'SPP baseline'.")
        expect(mutation_response['secretPushProtectionEnabled']).to be_nil
        expect(mutation_response['warnings']).to be_empty
        expect(gated_project.security_setting.reload.secret_push_protection_enabled).to be(false)
      end

      context 'when the policy mode is warn' do
        let(:policy_mode) { :warn }

        it 'saves the change and returns the warning on the payload', :aggregate_failures do
          post_graphql_mutation(mutation, current_user: gated_user)

          expect(mutation_response['errors']).to be_empty
          expect(mutation_response['secretPushProtectionEnabled']).to be(true)
          expect(mutation_response['warnings'].sole).to eq(
            "The change to the setting secret_push_protection_enabled would be blocked by the policy " \
              "'SPP baseline' if the policy were in enforce mode.")
          expect(gated_project.security_setting.reload.secret_push_protection_enabled).to be(true)
        end
      end

      context 'when no policy objects to the change' do
        before do
          allow(Govern::PolicyEngine::EvaluateService).to receive(:new).and_return(
            instance_double(Govern::PolicyEngine::EvaluateService,
              execute: Govern::PolicyEngine::EvaluateService::Result.new(verdict: :allow))
          )
        end

        it 'saves the change', :aggregate_failures do
          post_graphql_mutation(mutation, current_user: gated_user)

          expect(mutation_response['errors']).to be_empty
          expect(mutation_response['warnings']).to be_empty
          expect(gated_project.security_setting.reload.secret_push_protection_enabled).to be(true)
        end
      end
    end
  end
end
