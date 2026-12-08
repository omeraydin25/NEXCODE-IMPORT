# frozen_string_literal: true

require 'spec_helper'

RSpec.describe UserSettings::IdentitiesController, feature_category: :system_access do
  include LoginHelpers
  include SessionHelpers

  let(:user) { create(:user) }
  let(:state) { SecureRandom.uuid }

  before do
    sign_in(user)
  end

  shared_context 'with a pending IAM login challenge for the identity link' do
    let(:valid_challenge) { 'a' * 64 }
    let(:iam_redirect_url) { "https://iam.example.com/oauth2/authorize?login_verifier=#{'b' * 64}" }
    let(:accept_result) { ServiceResponse.success(payload: { redirect_to: iam_redirect_url }) }
    let(:accept_service) do
      instance_double(Authn::IamService::AcceptLoginChallengeService, execute: accept_result)
    end

    before do
      stub_feature_flags(iam_svc_login: true)
      allow(Authn::IamAuthService).to receive(:enabled?).and_return(true)
      allow(Authn::IamService::AcceptLoginChallengeService).to receive(:new).and_return(accept_service)
      stub_session(
        session_data: {
          identity_link_state: state,
          identity_link_provider: 'jwt',
          identity_link_extern_uid: 'jwt-uid',
          login_challenge: valid_challenge
        }
      )
    end
  end

  describe 'GET /-/user_settings/identities/new', :clean_gitlab_redis_sessions do
    subject(:request) { get new_user_settings_identities_path(state: state) }

    context 'when the state matches' do
      before do
        stub_session(
          session_data: {
            identity_link_state: state,
            identity_link_provider: 'jwt',
            identity_link_extern_uid: 'jwt-uid'
          }
        )
      end

      it 'returns 200 OK' do
        request

        expect(response).to have_gitlab_http_status(:ok)
      end

      context 'when the user has an existing matching identity' do
        before do
          create(:identity, user: user, provider: 'jwt', extern_uid: 'jwt-uid')
        end

        it 'redirects to the Password and authentication page' do
          request

          expect(response).to redirect_to profile_two_factor_auth_path
        end

        context 'with a pending IAM login challenge' do
          include_context 'with a pending IAM login challenge for the identity link'

          it 'accepts the challenge and redirects to IAM' do
            request

            expect(response).to redirect_to(iam_redirect_url)
          end
        end
      end

      it 'cancels to the Password and authentication page' do
        request

        expect(response.body).to include(%(href="#{profile_two_factor_auth_path}"))
      end

      context 'when the user cancels after a sign-in that left the link page as the return path' do
        include_context 'with a pending IAM login challenge for the identity link'

        let(:held_sign_in) { Time.zone.parse('2026-01-02 04:00:00.123456 UTC') }

        before do
          # The email code page posts JSON, and Devise keeps user_return_to for JSON requests.
          stub_session(
            session_data: {
              identity_link_state: state,
              identity_link_provider: 'jwt',
              identity_link_extern_uid: 'jwt-uid',
              login_challenge: valid_challenge,
              login_challenge_signed_in_at: held_sign_in.iso8601(6),
              user_return_to: new_user_settings_identities_path(state: state)
            }
          )
        end

        it 'accepts the challenge instead of holding it again' do
          get new_user_session_path(login_challenge: valid_challenge)

          expect(response).to redirect_to(iam_redirect_url)
          expect(Authn::IamService::AcceptLoginChallengeService).to have_received(:new)
            .with(challenge: valid_challenge, user: user, client_id: nil, signed_in_at: held_sign_in)
        end
      end
    end

    context 'when the state does not match' do
      it 'returns 403 forbidden' do
        request

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'when the pending link is bound to a different user' do
      let(:other_user) { create(:user) }

      before do
        stub_session(
          session_data: {
            identity_link_state: state,
            identity_link_provider: 'jwt',
            identity_link_extern_uid: 'jwt-uid',
            identity_link_user_id: other_user.id
          }
        )
      end

      it 'returns 403 forbidden' do
        request

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'when no user is bound to the pending link (already-authenticated link flow)' do
      before do
        stub_session(
          session_data: {
            identity_link_state: state,
            identity_link_provider: 'jwt',
            identity_link_extern_uid: 'jwt-uid'
          }
        )
      end

      it 'returns 200 OK' do
        request

        expect(response).to have_gitlab_http_status(:ok)
      end
    end

    context 'when the pending link is bound to the authenticated user' do
      before do
        stub_session(
          session_data: {
            identity_link_state: state,
            identity_link_provider: 'jwt',
            identity_link_extern_uid: 'jwt-uid',
            identity_link_user_id: user.id
          }
        )
      end

      it 'returns 200 OK' do
        request

        expect(response).to have_gitlab_http_status(:ok)
      end
    end
  end

  describe 'POST /-/user_settings/identities', :clean_gitlab_redis_sessions do
    subject(:request) { post user_settings_identities_path }

    context 'with valid parameters' do
      before do
        stub_session(
          session_data: {
            identity_link_state: state,
            identity_link_provider: 'jwt',
            identity_link_extern_uid: 'jwt-uid'
          }
        )
      end

      it 'redirects and notifies the user that authentication method was updated' do
        request

        expect(response).to redirect_to profile_two_factor_auth_path
        expect(flash[:notice]).to eq(_('Authentication method updated'))
      end

      context 'with a pending IAM login challenge' do
        include_context 'with a pending IAM login challenge for the identity link'

        it 'links the identity, then accepts the challenge and redirects to IAM' do
          expect { request }.to change { user.identities.count }.by(1)

          expect(response).to redirect_to(iam_redirect_url)
        end

        context 'with a sign-in time held in the session' do
          let(:held_sign_in) { Time.zone.parse('2026-01-02 04:00:00.123456 UTC') }
          let(:held_value) { held_sign_in.iso8601(6) }

          before do
            stub_session(
              session_data: {
                identity_link_state: state,
                identity_link_provider: 'jwt',
                identity_link_extern_uid: 'jwt-uid',
                login_challenge: valid_challenge,
                login_challenge_signed_in_at: held_value
              }
            )
          end

          it 'accepts with the held sign-in time and clears it' do
            request

            expect(Authn::IamService::AcceptLoginChallengeService).to have_received(:new)
              .with(challenge: valid_challenge, user: user, client_id: nil, signed_in_at: held_sign_in)
            expect(session[:login_challenge_signed_in_at]).to be_nil
          end

          context 'when the held sign-in time is not a valid time' do
            let(:held_value) { 'not-a-time' }

            it 'accepts without it' do
              request

              expect(response).to redirect_to(iam_redirect_url)
              expect(Authn::IamService::AcceptLoginChallengeService).to have_received(:new)
                .with(challenge: valid_challenge, user: user, client_id: nil, signed_in_at: nil)
            end
          end
        end

        context 'when IAM asks for a new sign-in' do
          let(:accept_result) { ServiceResponse.success(payload: { reauthenticate: true }) }

          it 'links the identity, then signs the user out and returns to sign-in with the challenge' do
            expect { request }.to change { user.identities.count }.by(1)

            expect(response).to redirect_to(new_user_session_path(login_challenge: valid_challenge))

            get profile_two_factor_auth_path

            expect(response).to redirect_to(new_user_session_path)
          end
        end
      end
    end

    context 'when required session data is not present' do
      before do
        stub_session(
          session_data: {
            identity_link_state: state,
            identity_link_provider: 'jwt'
          }
        )
      end

      it 'redirects and notifies the user that errors occurred' do
        request

        expect(response).to redirect_to profile_two_factor_auth_path
        expect(flash[:notice]).to eq(
          format(_('Error linking identity: %{errors}'), errors: 'Provider and Extern UID must be in the session.')
        )
      end
    end

    context 'when the pending link is bound to a different user' do
      let(:other_user) { create(:user) }

      before do
        stub_session(
          session_data: {
            identity_link_state: state,
            identity_link_provider: 'jwt',
            identity_link_extern_uid: 'jwt-uid',
            identity_link_user_id: other_user.id
          }
        )
      end

      it 'returns 403 forbidden and does not link the identity' do
        expect { request }.not_to change { user.identities.count }

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'when the pending link is bound to the authenticated user' do
      before do
        stub_session(
          session_data: {
            identity_link_state: state,
            identity_link_provider: 'jwt',
            identity_link_extern_uid: 'jwt-uid',
            identity_link_user_id: user.id
          }
        )
      end

      it 'links the identity and notifies the user' do
        request

        expect(response).to redirect_to profile_two_factor_auth_path
        expect(flash[:notice]).to eq(_('Authentication method updated'))
      end
    end

    context 'when saving the identity produces errors' do
      before do
        create(:identity, provider: 'jwt', extern_uid: 'jwt-uid')

        stub_session(
          session_data: {
            identity_link_state: state,
            identity_link_extern_uid: 'jwt-uid',
            identity_link_provider: 'jwt'
          }
        )
      end

      it 'redirects and notifies the user that errors occurred' do
        request

        expect(response).to redirect_to profile_two_factor_auth_path
        expect(flash[:notice]).to eq(
          format(_('Error linking identity: %{errors}'),
            errors: "Extern uid has already been taken. " \
              "Please contact your administrator to generate a unique extern_uid / NameID")
        )
      end
    end
  end
end
