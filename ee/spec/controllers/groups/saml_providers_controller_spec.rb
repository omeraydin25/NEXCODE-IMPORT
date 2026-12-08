# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::SamlProvidersController, feature_category: :system_access do
  let(:saml_provider) { create(:saml_provider, group: group) }
  let(:group) { create(:group, :private, parent_id: nil) }
  let(:user) { create(:user) }

  before do
    sign_in(user)
  end

  def stub_saml_config(enabled:)
    providers = enabled ? %i[group_saml] : []
    allow(Devise).to receive(:omniauth_providers).and_return(providers)
  end

  shared_examples '404 status' do
    it 'returns 404 status' do
      group.add_owner(user)

      subject

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end

  shared_examples 'configuration is prevented' do
    describe 'GET #show' do
      subject(:request_action) { get :show, params: { group_id: group } }

      it_behaves_like '404 status'
    end

    describe 'POST #create' do
      subject(:request_action) { post :create, params: { group_id: group, saml_provider: { enabled: 'false' } } }

      it_behaves_like '404 status'
    end

    describe 'PUT #update' do
      subject(:request_action) { put :update, params: { group_id: group, saml_provider: { enabled: 'false' } } }

      it_behaves_like '404 status'
    end
  end

  context 'when per group saml is unlicensed' do
    before do
      stub_licensed_features(group_saml: false)
      stub_saml_config(enabled: true)
    end

    it_behaves_like 'configuration is prevented'
  end

  context 'when per group saml is unconfigured' do
    before do
      stub_licensed_features(group_saml: true)
      stub_saml_config(enabled: false)
    end

    it_behaves_like 'configuration is prevented'
  end

  context 'when per group saml feature is enabled' do
    before do
      stub_saml_config(enabled: true)
      stub_licensed_features(group_saml: true)
    end

    describe 'GET #show' do
      subject(:request_action) { get :show, params: { group_id: group } }

      it 'shows configuration page' do
        group.add_owner(user)

        request_action

        expect(response).to render_template 'groups/saml_providers/show'
      end

      it 'has no SCIM token URL' do
        group.add_owner(user)

        request_action

        expect(assigns(:scim_token_url)).to be_nil
      end

      it 'has the SCIM token URL when it exists' do
        create(:group_scim_auth_access_token, group: group)
        group.add_owner(user)

        request_action

        expect(assigns(:scim_token_url)).to eq("http://localhost/api/scim/v2/groups/#{group.full_path}")
      end

      context 'when not on a top level group' do
        let(:group) { create(:group, :nested) }

        it_behaves_like '404 status'
      end

      context 'with unauthorized user' do
        it 'responds with 404' do
          group.add_developer(user)

          request_action

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end
    end

    context 'with a maintainer' do
      before do
        group.add_maintainer(user)
      end

      describe 'POST #create' do
        subject(:request_action) { post :create, params: { group_id: group, saml_provider: { enabled: 'false' } } }

        it 'responds with 404 and does not create a SAML provider', :aggregate_failures do
          expect { request_action }.not_to change { SamlProvider.count }

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      describe 'PUT #update' do
        subject(:request_action) { put :update, params: { group_id: group, saml_provider: { enabled: 'false' } } }

        it 'responds with 404 and does not update the SAML provider', :aggregate_failures do
          expect { request_action }.not_to change { saml_provider.reload.enabled }

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end
    end

    context 'with an owner' do
      before do
        group.add_owner(user)
      end

      context 'without update_saml_sso_setting' do
        before do
          stub_ability(user, group, update_saml_sso_setting: false)
        end

        it 'shows the configuration page' do
          get :show, params: { group_id: group }

          expect(response).to have_gitlab_http_status(:ok)
        end

        it 'responds with 404 to POST #create and does not create a SAML provider', :aggregate_failures do
          expect { post :create, params: { group_id: group, saml_provider: { enabled: 'false' } } }
            .not_to change { SamlProvider.count }

          expect(response).to have_gitlab_http_status(:not_found)
        end

        it 'responds with 404 to PUT #update and does not update the SAML provider', :aggregate_failures do
          expect { put :update, params: { group_id: group, saml_provider: { enabled: 'false' } } }
            .not_to change { saml_provider.reload.enabled }

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'without read_saml_sso_setting' do
        before do
          stub_ability(user, group, read_saml_sso_setting: false)
        end

        it 'responds with 404 to GET #show' do
          get :show, params: { group_id: group }

          expect(response).to have_gitlab_http_status(:not_found)
        end

        it 'creates the SAML provider on POST #create' do
          params = {
            group_id: group,
            saml_provider: {
              enabled: 'true',
              sso_url: 'https://saml.example.com/adfs/ls',
              certificate_fingerprint: '55:44:33:22:11:aa:bb:cc:dd:ee:ff:11:22:33:44:55:66:77:88:99'
            }
          }

          expect { post :create, params: params }.to change { SamlProvider.count }.by(1)
        end

        it 'updates the SAML provider on PUT #update' do
          expect { put :update, params: { group_id: group, saml_provider: { enabled: 'false' } } }
            .to change { saml_provider.reload.enabled }.to(false)
        end
      end
    end

    describe 'PUT #update' do
      subject(:request_action) do
        put :update, params:
          {
            group_id: group,
            saml_provider: {
              disable_password_authentication_for_enterprise_users: 'true',
              enforced_sso: 'true',
              default_membership_role: Gitlab::Access::MAINTAINER
            }
          }
      end

      before do
        group.add_owner(user)
      end

      it 'updates the settings' do
        expect do
          request_action
          saml_provider.reload
        end.to change { saml_provider.enforced_sso? }.to(true)
        .and change { saml_provider.disable_password_authentication_for_enterprise_users }.to(true)
        .and change { saml_provider.default_membership_role }.to(Gitlab::Access::MAINTAINER)
      end

      context 'when enabling group managed and owner has linked identity' do
        subject(:request_action) do
          put :update, params: {
            group_id: group,
            saml_provider: { enforced_sso: 'true', enforced_group_managed_accounts: 'true' }
          }
        end

        before do
          create(:group_saml_identity, saml_provider: saml_provider, user: user)
        end

        context 'when group_managed_accounts feature flag is enabled' do
          before do
            stub_feature_flags(group_managed_accounts: true)
          end

          it 'updates the flags' do
            expect do
              request_action
              saml_provider.reload
            end.to change { saml_provider.enforced_group_managed_accounts? }.to(true)
          end
        end

        context 'when group_managed_accounts feature flag is disabled' do
          before do
            stub_feature_flags(group_managed_accounts: false)
          end

          it 'does not update the setting' do
            expect do
              request_action
              saml_provider.reload
            end.not_to change { saml_provider.enforced_group_managed_accounts? }.from(false)
          end
        end
      end

      context 'when enabling group managed and owner has not linked identity' do
        subject(:request_action) do
          put :update, params: {
            group_id: group,
            saml_provider: { enforced_sso: 'true', enforced_group_managed_accounts: 'true' }
          }
        end

        before do
          stub_feature_flags(group_managed_accounts: true)
        end

        it 'does not update the flags' do
          expect do
            request_action
            saml_provider.reload
          end.not_to change { saml_provider.enforced_group_managed_accounts? }
        end
      end

      context 'when setting a member_role' do
        let(:member_role) { create(:member_role, namespace: group) }

        subject(:request_action) do
          put :update, params:
            {
              group_id: group,
              saml_provider: {
                member_role_id: member_role.id
              }
            }
        end

        before do
          stub_licensed_features(group_saml: true, custom_roles: custom_roles_enabled)
        end

        context 'when custom roles are not enabled' do
          let(:custom_roles_enabled) { false }

          it 'does not update the member_role' do
            expect do
              request_action
              saml_provider.reload
            end.not_to change { saml_provider.member_role }
          end
        end

        context 'when custom roles are enabled' do
          let(:custom_roles_enabled) { true }

          it 'updates the member_role' do
            expect do
              request_action
              saml_provider.reload
            end.to change { saml_provider.member_role }.to(member_role)
          end
        end
      end

      context 'when disabling SAML without URL and fingerprint' do
        subject(:request_action) do
          put :update, params:
            {
              group_id: group,
              saml_provider: {
                enabled: 'false',
                sso_url: '',
                certificate_fingerprint: ''
              }
            }
        end

        before do
          saml_provider
        end

        it 'disables SAML and persists blank URL and fingerprint' do
          request_action
          saml_provider.reload

          expect(saml_provider.enabled?).to be(false)
          expect(saml_provider.sso_url).to be_blank
          expect(saml_provider.certificate_fingerprint).to be_blank
        end

        it 'responds successfully' do
          request_action

          expect(response).to have_gitlab_http_status(:ok)
        end
      end
    end

    describe 'SCIM token section after saving the form' do
      render_views

      let(:scim_app_selector) { '#js-scim-token-app' }

      before do
        group.add_owner(user)
      end

      it 'enables the section when an update enables SAML' do
        create(:saml_provider, group: group, enabled: false)

        put :update, params: { group_id: group, saml_provider: { enabled: 'true' } }

        expect(response.body).to have_css("#{scim_app_selector}[data-saml-provider-enabled='true']")
      end

      it 'disables the section when an update disables SAML' do
        create(:saml_provider, group: group, enabled: true)

        put :update, params: { group_id: group, saml_provider: { enabled: 'false' } }

        expect(response.body).to have_css("#{scim_app_selector}[data-saml-provider-enabled='false']")
      end

      it 'keeps the section disabled when an update fails validation' do
        create(:saml_provider, group: group, enabled: false)

        put :update, params: { group_id: group, saml_provider: { enabled: 'true', sso_url: 'not a url' } }

        expect(response.body).to have_css("#{scim_app_selector}[data-saml-provider-enabled='false']")
      end

      it 'keeps the SCIM token URL after an update when a token exists' do
        scim_token = create(:group_scim_auth_access_token, group: group)
        create(:saml_provider, group: group, enabled: true)

        put :update, params: { group_id: group, saml_provider: { enabled: 'true' } }

        scim_url = scim_token.as_entity_json[:scim_api_url]
        expect(response.body).to have_css("#{scim_app_selector}[data-endpoint-url='#{scim_url}']")
      end

      it 'has no SCIM token URL after an update when no token exists', :aggregate_failures do
        create(:saml_provider, group: group, enabled: true)

        put :update, params: { group_id: group, saml_provider: { enabled: 'true' } }

        expect(response.body).to have_css(scim_app_selector)
        expect(response.body).to have_no_css("#{scim_app_selector}[data-endpoint-url]")
      end

      it 'keeps the section disabled when a create fails validation' do
        post :create, params: { group_id: group, saml_provider: { enabled: 'true', sso_url: 'not a url' } }

        expect(response.body).to have_css("#{scim_app_selector}[data-saml-provider-enabled='false']")
      end

      it 'enables the section when SAML is created enabled' do
        post :create, params: {
          group_id: group,
          saml_provider: {
            enabled: 'true',
            sso_url: 'https://saml.example.com/adfs/ls',
            certificate_fingerprint: '55:44:33:22:11:aa:bb:cc:dd:ee:ff:11:22:33:44:55:66:77:88:99'
          }
        }

        expect(response.body).to have_css("#{scim_app_selector}[data-saml-provider-enabled='true']")
      end
    end
  end
end
