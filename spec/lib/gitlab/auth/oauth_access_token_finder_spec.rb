# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Auth::OauthAccessTokenFinder, feature_category: :system_access do
  let_it_be(:user) { create(:user) }

  describe '.find!' do
    subject(:find) { described_class.find!(raw_token) }

    context 'with a Doorkeeper token' do
      let_it_be(:oauth_application) { create(:oauth_application, owner: user) }

      let(:doorkeeper_token) do
        create(:oauth_access_token, application_id: oauth_application.id, resource_owner_id: user.id, scopes: 'api')
      end

      let(:raw_token) { doorkeeper_token.plaintext_token }

      it 'returns the token' do
        expect(find).to eq(doorkeeper_token)
      end

      it 'revokes the previous refresh token and links the composite identity', :aggregate_failures do
        allow(OauthAccessToken).to receive(:by_token).with(raw_token).and_return(doorkeeper_token)

        expect(doorkeeper_token).to receive(:revoke_previous_refresh_token!)
        expect(::Gitlab::Auth::Identity).to receive(:link_from_oauth_token).with(doorkeeper_token)

        find
      end
    end

    context 'with an IAM token' do
      include_context 'with IAM authentication setup'

      let(:raw_token) do
        create_iam_access_token(user: user, issuer: iam_issuer, private_key: private_key, kid: kid, scopes: %w[api])
      end

      it 'returns the IAM token without a Doorkeeper lookup', :aggregate_failures do
        expect(OauthAccessToken).not_to receive(:by_token)

        expect(find).to be_a(::Authn::Tokens::IamOauthToken)
        expect(find.user).to eq(user)
      end
    end

    context 'with an unknown token' do
      let(:raw_token) { 'invalid' }

      it 'raises UnauthorizedError' do
        expect { find }.to raise_error(Gitlab::Auth::UnauthorizedError)
      end
    end

    context 'when the composite identity is not valid', :request_store do
      include_context 'with IAM authentication setup'

      let_it_be(:service_account) { create(:user, :service_account, composite_identity_enforced: true) }
      let_it_be(:other_service_account) { create(:user, :service_account, composite_identity_enforced: true) }

      let(:raw_token) do
        create_iam_access_token(user: service_account, issuer: iam_issuer, private_key: private_key, kid: kid,
          scopes: ['api', "user:#{other_service_account.id}"])
      end

      it 'raises UnauthorizedError' do
        expect { find }.to raise_error(Gitlab::Auth::UnauthorizedError)
      end
    end
  end
end
