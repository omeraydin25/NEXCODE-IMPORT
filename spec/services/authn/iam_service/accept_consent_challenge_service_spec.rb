# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Authn::IamService::AcceptConsentChallengeService, feature_category: :system_access do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:user) { create(:user) }
  let_it_be(:oauth_application) { create(:oauth_application) }

  let(:iam_service_url) { 'https://iam.example.com' }
  let(:challenge) { 'a' * 64 }
  let(:granted_scopes) { %w[openid profile] }
  let(:client_id) { oauth_application.uid }
  let(:client_name) { 'Test App' }
  let(:requested_scopes) { %w[openid profile] }
  let(:client_scopes) { %w[openid profile email] }
  let(:ip_address) { '198.51.100.42' }
  let(:user_agent) { 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)' }
  let(:redirect_url) { "#{iam_service_url}/oauth2/authorize?consent_verifier=#{'b' * 64}" }

  let(:grpc_client) { instance_double(Authn::IamService::GrpcClient) }
  let(:service_kwargs) do
    {
      challenge: challenge,
      user: user,
      granted_scopes: granted_scopes,
      client_id: client_id,
      client_name: client_name,
      requested_scopes: requested_scopes,
      client_scopes: client_scopes,
      ip_address: ip_address,
      user_agent: user_agent,
      client: grpc_client
    }
  end

  let(:service) { described_class.new(**service_kwargs) }

  subject(:result) { service.execute }

  before do
    allow(Authn::IamAuthService).to receive(:url).and_return(iam_service_url)
  end

  describe '#execute' do
    let(:response) { ::Gitlab::Iam::Auth::V1::ConsentServiceAcceptResponse.new(redirect_to: redirect_url) }

    before do
      allow(grpc_client).to receive(:accept_consent_challenge).and_return(response)
    end

    context 'when the response is valid' do
      it 'returns the redirect URL', :aggregate_failures do
        expect(result).to be_success
        expect(result.payload[:redirect_to]).to eq(redirect_url)
      end

      it 'sends the correct gRPC request' do
        result

        expect(grpc_client).to have_received(:accept_consent_challenge).with(
          challenge: challenge,
          granted_scopes: granted_scopes
        )
      end

      it 'creates a consent record', :aggregate_failures do
        expect { result }.to change { Authn::OauthConsent.count }.by(1)

        consent = Authn::OauthConsent.last
        expect(consent.consent_challenge).to eq(challenge)
        expect(consent.user).to eq(user)
        expect(consent.client_id).to eq(client_id)
        expect(consent.requested_scopes).to eq(requested_scopes)
        expect(consent.granted_scopes).to eq(granted_scopes)
        expect(consent).to be_authorized
      end

      context 'when the client_id has no local oauth_applications row (cross-cell client)' do
        let(:client_id) { 'iam-only-nonexistent-uid' }

        it 'persists the consent record without a local application', :aggregate_failures do
          expect { result }.to change { Authn::OauthConsent.count }.by(1)
          expect(Authn::OauthConsent.last.client_id).to eq(client_id)
        end
      end

      it 'emits an audit event' do
        expect(::Gitlab::Audit::Auditor).to receive(:audit).with({
          name: 'user_authorized_iam_oauth_application',
          author: user,
          scope: user,
          target: user,
          target_details: client_name,
          message: 'User authorized an OAuth application.',
          additional_details: {
            application_id: client_id,
            application_name: client_name,
            scopes: client_scopes,
            requested_scopes: requested_scopes,
            granted_scopes: granted_scopes,
            user_agent: user_agent
          },
          ip_address: ip_address
        })

        result
      end

      context 'when ip_address and user_agent are not provided' do
        let(:service_kwargs) { super().except(:ip_address, :user_agent) }

        it 'emits an audit event with nil ip_address and user_agent' do
          expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
            hash_including(
              ip_address: nil,
              additional_details: hash_including(user_agent: nil)
            )
          )

          result
        end
      end
    end

    context 'when the consent record is invalid' do
      let(:log_message) { 'IAM consent challenge accept failed' }

      before do
        allow(Authn::OauthConsent).to receive(:create!).and_raise(ActiveRecord::RecordInvalid.new(Authn::OauthConsent.new))
      end

      include_examples 'iam consent persistence failure handling'
    end

    context 'when the consent record already exists' do
      let(:log_message) { 'IAM consent challenge accept failed' }

      before do
        create(:oauth_consent, consent_challenge: challenge, user: user, client_id: client_id)
      end

      include_examples 'iam consent persistence failure handling'
    end

    context 'when IAM answers with an error' do
      where(:grpc_reason, :expected_reason) do
        :invalid_request     | :service_unavailable
        :not_found           | :invalid_request
        :failed_precondition | :invalid_request
        :unavailable         | :service_unavailable
        :timeout             | :service_unavailable
        :conflict            | :service_unavailable
        :unknown             | :service_unavailable
      end

      with_them do
        let(:error) do
          Authn::IamService::GrpcClient::RequestError.new(
            'IAM service request failed', reason: grpc_reason, rpc: :accept_consent_challenge)
        end

        before do
          allow(grpc_client).to receive(:accept_consent_challenge).and_raise(error)
          allow(Gitlab::AuthLogger).to receive(:error)
        end

        it_behaves_like 'does not create a consent record'
        it_behaves_like 'does not emit IAM consent audit event'

        it 'maps the gRPC error reason and logs it', :aggregate_failures do
          expect(result).to be_error
          expect(result.reason).to eq(expected_reason)
          expect(result.message).to eq('IAM service request failed')
          expect(Gitlab::AuthLogger).to have_received(:error)
            .with(hash_including(Labkit::Fields::GL_USER_ID => user.id, reason: grpc_reason.to_s))
        end
      end
    end

    context 'when redirect_to is missing' do
      let(:response) { ::Gitlab::Iam::Auth::V1::ConsentServiceAcceptResponse.new(redirect_to: '') }

      it_behaves_like 'does not create a consent record'

      include_examples 'iam service error response with user',
        reason: :invalid_response,
        message: 'IAM consent accept response missing redirect_to'

      include_examples 'does not emit IAM consent audit event'
    end

    context 'when redirect_to is an untrusted URL' do
      let(:response) { ::Gitlab::Iam::Auth::V1::ConsentServiceAcceptResponse.new(redirect_to: 'https://untrusted.example.com/oauth2/authorize') }

      it_behaves_like 'does not create a consent record'

      include_examples 'iam service error response with user',
        reason: :invalid_redirect_url,
        message: 'IAM consent accept response contains invalid redirect URL'

      include_examples 'does not emit IAM consent audit event'
    end
  end
end
