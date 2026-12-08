# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Authn::AgnosticTokenIdentifier, feature_category: :system_access do
  describe '.token_type' do
    context 'when Gitlab.ee? is true' do
      let_it_be(:organization) { create(:organization) }
      let_it_be(:group) { create(:group) }
      let_it_be(:scim_oauth_token) { create(:scim_oauth_access_token, organization: organization) }
      let_it_be(:group_scim_token) { create(:group_scim_auth_access_token, group: group) }

      it 'identifies ScimOauthAccessToken' do
        expect(described_class.token_type(scim_oauth_token.token)).to eq(::Authn::Tokens::ScimAccessToken)
      end

      it 'identifies GroupScimAuthAccessToken' do
        expect(described_class.token_type(group_scim_token.token)).to eq(::Authn::Tokens::ScimAccessToken)
      end

      context 'when the personal access token prefix is a prefix of the instance token prefix' do
        before do
          stub_application_setting(instance_token_prefix: 'ACME', personal_access_token_prefix: 'ACME')
        end

        it 'identifies ScimOauthAccessToken' do
          token = create(:scim_oauth_access_token, organization: organization).token

          expect(token).to start_with('ACME-glsoat-')
          expect(described_class.token_type(token)).to eq(::Authn::Tokens::ScimAccessToken)
        end

        it 'identifies GroupScimAuthAccessToken' do
          token = create(:group_scim_auth_access_token, group: group).token

          expect(token).to start_with('ACME-glsoat-')
          expect(described_class.token_type(token)).to eq(::Authn::Tokens::ScimAccessToken)
        end
      end
    end
  end
end
