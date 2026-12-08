# frozen_string_literal: true

require 'spec_helper'

RSpec.describe OmniauthCallbacksController, feature_category: :system_access do
  include LoginHelpers

  describe '#openid_connect' do
    let(:user) { create(:omniauth_user, extern_uid: extern_uid, provider: provider) }
    let(:extern_uid) { 'my-uid' }
    let(:provider) { 'openid_connect' }

    before do
      prepare_provider_route('openid_connect')

      mock_auth_hash(provider, extern_uid, user.email, additional_info: {})

      request.env['devise.mapping'] = Devise.mappings[:user]
      request.env['omniauth.auth'] = Rails.application.env_config['omniauth.auth']
    end

    it_behaves_like 'known sign in' do
      let(:post_action) { post provider }
    end

    it_behaves_like 'omniauth sign in that remembers user with two factor disabled'

    it_behaves_like 'when user has dismissed broadcast messages' do
      let(:post_action) { post provider }
    end

    it 'allows sign in' do
      post provider

      expect(request.env['warden']).to be_authenticated
    end

    context 'when a user has 2FA enabled' do
      let(:user) { create(:omniauth_user, :two_factor, extern_uid: extern_uid, provider: provider) }

      it_behaves_like 'omniauth sign in that remembers user with two factor enabled'
    end

    context 'when multiple OIDC providers are configured' do
      let(:oidc_providers) do
        [
          {
            'name' => 'openid_connect',
            'args' => {
              'name' => 'openid_connect',
              'strategy_class' => "OmniAuth::Strategies::OpenIDConnect",
              'client_options' => { 'gitlab' => {} }
            }
          },
          {
            'name' => 'openid_connect2',
            'args' => {
              'name' => 'openid_connect2',
              'strategy_class' => "OmniAuth::Strategies::OpenIDConnect",
              'client_options' => { 'gitlab' => {} }
            }
          }
        ]
      end

      let(:provider_settings) { oidc_providers.map { |provider| Gitlab::Configs.build_options(provider) } }
      let(:provider_names) { provider_settings.map(&:name).map(&:to_s) }

      context 'when a non-default provider is used', :aggregate_failures do
        let(:provider2) { provider_names[1] }
        let(:user) { create(:omniauth_user, extern_uid: "my-uid2", provider: provider2.to_sym) }

        controller(described_class) do
          alias_method :openid_connect2, :handle_omniauth
        end

        before do
          prepare_provider_route(provider2)
          allow(routes).to receive(:generate_extras).and_return(["/users/auth/#{provider2}/callback", []])

          stub_omniauth_setting(
            enabled: true,
            block_auto_created_users: false,
            allow_single_sign_on: provider_names,
            providers: provider_settings
          )

          request.env['devise.mapping'] = Devise.mappings[:user]
          request.env['omniauth.auth'] = Rails.application.env_config['omniauth.auth']

          mock_auth_hash(provider2, "my-uid2", user.email)
          stub_omniauth_provider(provider2, context: request)
        end

        it 'authenticates a user with the non-default provider' do
          prov_names = provider_names.map(&:to_sym)

          expect(controller).to receive(provider2.to_sym).and_call_original
          expect(AuthHelper.oidc_providers).to match(prov_names)

          post provider2.to_sym

          expect(request.env['warden']).to be_authenticated
        end
      end
    end

    it_behaves_like "sets provider_2FA session variable according to bypass_two_factor return value"

    context 'for step-up authentication' do
      context 'with different step-up authentication configurations' do
        using RSpec::Parameterized::TableSyntax

        let(:ommiauth_provider_config_with_step_up_auth) do
          build(:omniauth_provider_config,
            id_token_required: required_id_token_claims,
            id_token_included: included_id_token_claims)
        end

        before do
          mock_auth_hash(provider, extern_uid, user.email, additional_info: { extra: { raw_info: mock_auth_hash_extra_raw_info } })

          request.env['omniauth.auth'] = Rails.application.env_config['omniauth.auth']
          session['omniauth_step_up_auth'] = { 'openid_connect' => { 'admin_mode' => { 'state' => 'requested' } } }

          stub_omniauth_setting(enabled: true, auto_link_user: true, block_auto_created_users: false, providers: [ommiauth_provider_config_with_step_up_auth])
        end

        where(:required_id_token_claims, :included_id_token_claims, :mock_auth_hash_extra_raw_info, :step_up_auth_authenticated) do
          { claim_1: 'gold' } | nil                          | { claim_1: 'gold' }                         | 'succeeded'
          { claim_1: 'gold' } | nil                          | { claim_1: 'gold', claim_2: 'mfa' }         | 'succeeded'
          { claim_1: 'gold' } | nil                          | { claim_1: 'silver' }                       | 'failed'
          { claim_1: 'gold' } | nil                          | { claim_1: 'silver', claim_2: 'other_amr' } | 'failed'
          { claim_1: 'gold' } | nil                          | { claim_1: nil }                            | 'failed'
          { claim_1: 'gold' } | nil                          | { claim_3: 'other_value' }                  | 'failed'
          { claim_1: 'gold' } | nil                          | {}                                          | 'failed'

          nil                 | { claim_2: %w[mfa fpt] }     | { claim_2: 'mfa', claim_3: 'other_value' }  | 'succeeded'
          nil                 | { claim_2: %w[mfa fpt] }     | { claim_2: 'fpt' }                          | 'succeeded'
          nil                 | { claim_2: %w[mfa fpt] }     | { claim_2: 'other_amr' }                    | 'failed'

          { claim_1: 'gold' } | { claim_1: ['gold'] }        | { claim_1: 'gold' }                         | 'succeeded'
          { claim_1: 'gold' } | { claim_1: %w[gold silver] } | { claim_1: 'gold' }                         | 'succeeded'
          { claim_1: 'gold' } | { claim_1: %w[gold silver] } | { claim_1: 'silver' }                       | 'failed'
          { claim_1: 'gold' } | { claim_2: %w[mfa fpt] }     | { claim_1: 'gold', claim_2: 'mfa' }         | 'succeeded'
          { claim_1: 'gold' } | { claim_2: %w[mfa fpt] }     | { claim_1: 'gold', claim_2: 'other_amr' }   | 'failed'
          { claim_1: 'gold' } | { claim_2: %w[mfa fpt] }     | { claim_1: 'silver', claim_2: 'mfa' }       | 'failed'
          { claim_1: 'gold' } | { claim_2: %w[mfa fpt] }     | { claim_1: 'silver', claim_2: 'other_amr' } | 'failed'
        end

        with_them do
          context 'when user is signed in' do
            before do
              sign_in user
            end

            it 'evaluates step-up authentication conditions and stores result in session' do
              get provider

              expect(session.to_h.dig('omniauth_step_up_auth', 'openid_connect', 'admin_mode', 'state'))
                .to eq step_up_auth_authenticated
            end

            context 'when feature flag :omniauth_step_up_auth_for_admin_mode disabled' do
              before do
                stub_feature_flags(omniauth_step_up_auth_for_admin_mode: false)
                session.delete 'omniauth_step_up_auth'
              end

              it 'does not store step-up authentication evaluation result in session' do
                get provider

                expect(session).not_to include 'omniauth_step_up_auth'
              end
            end
          end

          context 'when user is not signed in' do
            before do
              session.delete 'omniauth_step_up_auth'
            end

            it 'does not store step-up authentication evaluation result in session' do
              get provider

              expect(session).not_to include 'omniauth_step_up_auth'
            end
          end
        end
      end

      context 'without step-up authentication configuration' do
        let(:ommiauth_provider_config_with_step_up_auth) { build(:omniauth_provider_config, :no_step_up_auth) }

        it 'does not add session key "step_up_auth"' do
          get provider

          expect(session).not_to include 'omniauth_step_up_auth'
        end
      end

      context 'for namespace scope' do
        using RSpec::Parameterized::TableSyntax

        let(:ommiauth_provider_config_with_namespace_step_up_auth) do
          build(:omniauth_provider_config, :with_namespace_scope,
            id_token_required: required_id_token_claims,
            id_token_included: included_id_token_claims)
        end

        before do
          mock_auth_hash(provider, extern_uid, user.email, additional_info: { extra: { raw_info: mock_auth_hash_extra_raw_info } })

          request.env['omniauth.auth'] = Rails.application.env_config['omniauth.auth']
          session['omniauth_step_up_auth'] = { 'openid_connect' => { 'namespace' => { 'state' => 'requested' } } }

          stub_omniauth_setting(enabled: true, auto_link_user: true, block_auto_created_users: false, providers: [ommiauth_provider_config_with_namespace_step_up_auth])
        end

        where(:required_id_token_claims, :included_id_token_claims, :mock_auth_hash_extra_raw_info, :step_up_auth_authenticated) do
          { claim_1: 'silver' } | nil                          | { claim_1: 'silver' }                       | 'succeeded'
          { claim_1: 'silver' } | nil                          | { claim_1: 'gold' }                         | 'failed'
          nil                   | { claim_2: %w[mfa fpt] }     | { claim_2: 'mfa' }                          | 'succeeded'
          { claim_1: 'silver' } | { claim_2: %w[mfa fpt] }     | { claim_1: 'silver', claim_2: 'mfa' }       | 'succeeded'
          { claim_1: 'silver' } | { claim_2: %w[mfa fpt] }     | { claim_1: 'silver', claim_2: 'other_amr' } | 'failed'
        end

        with_them do
          context 'when user is signed in' do
            before do
              sign_in user
            end

            it 'evaluates step-up authentication conditions for namespace scope' do
              get provider

              expect(session.to_h.dig('omniauth_step_up_auth', 'openid_connect', 'namespace', 'state'))
                .to eq step_up_auth_authenticated
            end

            context 'when feature flag :omniauth_step_up_auth_for_namespace is disabled' do
              before do
                stub_feature_flags(omniauth_step_up_auth_for_namespace: false)
                session.delete 'omniauth_step_up_auth'
              end

              it 'does not store step-up authentication evaluation result in session' do
                get provider

                expect(session).not_to include 'omniauth_step_up_auth'
              end
            end
          end
        end
      end

      context 'with both admin_mode and namespace scopes configured' do
        let(:ommiauth_provider_config_with_both_scopes) do
          build(:omniauth_provider_config, :with_both_scopes)
        end

        before do
          mock_auth_hash(provider, extern_uid, user.email, additional_info: { extra: { raw_info: { claim_1: 'gold' } } })
          request.env['omniauth.auth'] = Rails.application.env_config['omniauth.auth']
          stub_omniauth_setting(enabled: true, auto_link_user: true, block_auto_created_users: false, providers: [ommiauth_provider_config_with_both_scopes])
          sign_in user
        end

        context 'when both scopes are requested' do
          before do
            session['omniauth_step_up_auth'] = {
              'openid_connect' => {
                'admin_mode' => { 'state' => 'requested' },
                'namespace' => { 'state' => 'requested' }
              }
            }
          end

          it 'evaluates both admin_mode and namespace scopes' do
            get provider

            expect(session.to_h.dig('omniauth_step_up_auth', 'openid_connect', 'admin_mode', 'state'))
              .to eq 'succeeded'
            expect(session.to_h.dig('omniauth_step_up_auth', 'openid_connect', 'namespace', 'state'))
              .to eq 'failed' # gold claim doesn't meet silver requirement
          end
        end

        context 'when only admin_mode feature flag is enabled' do
          before do
            stub_feature_flags(omniauth_step_up_auth_for_namespace: false)
            session['omniauth_step_up_auth'] = {
              'openid_connect' => {
                'admin_mode' => { 'state' => 'requested' },
                'namespace' => { 'state' => 'requested' }
              }
            }
          end

          it 'only evaluates admin_mode scope' do
            get provider

            expect(session.to_h.dig('omniauth_step_up_auth', 'openid_connect', 'admin_mode', 'state'))
              .to eq 'succeeded'
            expect(session.to_h.dig('omniauth_step_up_auth', 'openid_connect', 'namespace', 'state'))
              .to eq 'requested' # unchanged
          end
        end

        context 'when only namespace feature flag is enabled' do
          before do
            stub_feature_flags(omniauth_step_up_auth_for_admin_mode: false)
            session['omniauth_step_up_auth'] = {
              'openid_connect' => {
                'admin_mode' => { 'state' => 'requested' },
                'namespace' => { 'state' => 'requested' }
              }
            }
          end

          it 'only evaluates namespace scope' do
            get provider

            expect(session.to_h.dig('omniauth_step_up_auth', 'openid_connect', 'admin_mode', 'state'))
              .to eq 'requested' # unchanged
            expect(session.to_h.dig('omniauth_step_up_auth', 'openid_connect', 'namespace', 'state'))
              .to eq 'failed'
          end
        end
      end
    end

    it 'does not log saml_response for debugging' do
      expect(Gitlab::AuthLogger).not_to receive(:info).with(payload_type: 'saml_response', saml_response: anything)

      get provider
    end
  end
end
