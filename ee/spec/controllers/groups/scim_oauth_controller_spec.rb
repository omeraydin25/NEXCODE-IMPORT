# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::ScimOauthController, feature_category: :system_access do
  let(:group) { create(:group, :private, parent_id: nil) }
  let(:user) { create(:user) }

  before do
    sign_in(user)
  end

  def stub_saml_config(enabled:)
    providers = enabled ? %i[group_saml] : []
    allow(Devise).to receive(:omniauth_providers).and_return(providers)
  end

  context 'when the feature is configured' do
    before do
      stub_saml_config(enabled: true)
      stub_licensed_features(group_saml: true)
    end

    describe 'POST #create with a maintainer' do
      subject(:create_token) { post :create, params: { group_id: group }, format: :json }

      let!(:scim_token) { create(:group_scim_auth_access_token, group: group) }

      before do
        create(:saml_provider, group: group)
        group.add_maintainer(user)
      end

      it 'responds with 404 and does not reset the SCIM token', :aggregate_failures do
        expect { create_token }.not_to change { scim_token.reload.token }

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    describe 'POST #create with an owner' do
      subject(:create_token) { post :create, params: { group_id: group }, format: :json }

      let!(:scim_token) { create(:group_scim_auth_access_token, group: group) }

      before do
        create(:saml_provider, group: group)
        group.add_owner(user)
      end

      context 'without reset_scim_token' do
        before do
          stub_ability(user, group, reset_scim_token: false)
        end

        it 'responds with 404 and does not reset the SCIM token', :aggregate_failures do
          expect { create_token }.not_to change { scim_token.reload.token }

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'without the SAML SSO setting permissions' do
        before do
          stub_ability(user, group, read_saml_sso_setting: false, update_saml_sso_setting: false)
        end

        it 'resets the SCIM token' do
          expect { create_token }.to change { scim_token.reload.token }
        end
      end
    end

    describe 'POST #create' do
      subject(:create_token) { post :create, params: { group_id: group }, format: :json }

      before do
        group.add_owner(user)
      end

      context 'when the group SAML provider is enabled' do
        before do
          create(:saml_provider, group: group)
        end

        context 'without token' do
          it 'creates a new SCIM token record' do
            expect { create_token }.to change { GroupScimAuthAccessToken.count }.by(1)
          end

          context 'with json format' do
            before do
              create_token
            end

            it 'shows the token' do
              expect(json_response['scim_token']).not_to be_empty
            end

            it 'shows the url' do
              expect(json_response['scim_api_url']).to eq("http://localhost/api/scim/v2/groups/#{group.full_path}")
            end
          end
        end

        context 'with token' do
          let!(:scim_token) { create(:group_scim_auth_access_token, group: group) }

          it 'does not create a new SCIM token record' do
            expect { create_token }.not_to change { ScimOauthAccessToken.count }
          end

          it 'updates the token' do
            expect { create_token }.to change { scim_token.reload.token }
          end

          context 'with json format' do
            before do
              create_token
            end

            it 'shows the token' do
              expect(json_response['scim_token']).to eq(scim_token.reload.token)
            end

            it 'shows the url' do
              expect(json_response['scim_api_url']).not_to be_empty
            end
          end
        end
      end

      context 'when the group has no SAML provider configured at all' do
        it 'returns not found' do
          create_token

          expect(response).to have_gitlab_http_status(:not_found)
        end

        it 'does not create a SCIM token' do
          expect { create_token }.not_to change { GroupScimAuthAccessToken.count }
        end
      end

      context 'when the group SAML provider is disabled' do
        before do
          create(:saml_provider, group: group, enabled: false)
        end

        context 'without token' do
          it 'returns not found' do
            create_token

            expect(response).to have_gitlab_http_status(:not_found)
          end

          it 'does not create a SCIM token' do
            expect { create_token }.not_to change { GroupScimAuthAccessToken.count }
          end
        end

        context 'with token' do
          let!(:scim_token) { create(:group_scim_auth_access_token, group: group) }

          it 'still allows the existing token to be reset' do
            expect { create_token }.to change { scim_token.reload.token }
          end

          it 'does not create a new SCIM token record' do
            expect { create_token }.not_to change { GroupScimAuthAccessToken.count }
          end

          it 'shows the token' do
            create_token

            expect(json_response['scim_token']).to eq(scim_token.reload.token)
          end
        end
      end
    end
  end
end
