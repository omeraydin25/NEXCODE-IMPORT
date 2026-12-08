# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyPlatform::Token, feature_category: :security_policy_management do
  let_it_be(:cloud_connector_key) { create(:cloud_connector_keys) }
  let_it_be(:organization) { create(:organization) }
  let_it_be(:user) { create(:user) }

  before do
    # CachingKeyLoader memoizes Keys.current at the class level, which leaks across specs. Pin it to ours.
    allow(::CloudConnector::CachingKeyLoader).to receive(:private_jwk).and_return(cloud_connector_key.to_jwk)
  end

  def decode(token)
    JWT.decode(token, cloud_connector_key.public_key, true, algorithm: 'RS256').first
  end

  shared_examples 'a Policy Platform token' do
    it 'names the organization and lives under the 15 minutes ADR 002 caps tokens at', :aggregate_failures do
      expect(payload['gitlab']).to include('origin_id' => organization.uuid, 'identity_kind' => 'user')
      expect(payload['exp'] - payload['iat']).to eq(described_class::TTL)
      expect(payload['exp'] - payload['iat']).to be <= 15.minutes.to_i
    end

    it 'names no party it acts for, which the service rejects' do
      expect(payload['gitlab']).not_to have_key('identities')
    end

    it 'mints a new token on each call' do
      expect(decode(mint_again)['jti']).not_to eq(payload['jti'])
    end

    context 'when signing fails' do
      let(:signing_error) { RuntimeError.new('Cloud Connector: no key found') }

      before do
        allow(::CloudConnector::CachingKeyLoader).to receive(:private_jwk).and_raise(signing_error)
      end

      it 'tracks the error and raises MintFailed', :aggregate_failures do
        expect(::Gitlab::ErrorTracking).to receive(:track_exception)
          .with(signing_error, hash_including(policy_platform_token_mint: true))

        expect { mint }.to raise_error(described_class::MintFailed) { |error| expect(error.cause).to eq(signing_error) }
      end
    end
  end

  describe 'errors' do
    it 'groups the guard failures under Refused, and every error under Error', :aggregate_failures do
      expect(described_class::CompositeIdentityError).to be < described_class::Refused
      expect(described_class::NotAMemberError).to be < described_class::Refused
      expect(described_class::Refused).to be < described_class::Error
      expect(described_class::MintFailed).to be < described_class::Error
      expect(described_class::MintFailed).not_to be <= described_class::Refused
    end
  end

  describe '.for_user' do
    subject(:mint) { described_class.for_user(user, organization: organization) }

    let(:payload) { decode(mint) }
    let(:mint_again) { described_class.for_user(user, organization: organization) }

    before_all do
      create(:organization_user, organization: organization, user: user)
    end

    it_behaves_like 'a Policy Platform token'

    it 'carries only the main audience, so the service admits it on every user RPC' do
      expect(payload['aud']).to eq(%w[gitlab-policy-platform])
    end

    it 'names the acting user and the member role', :aggregate_failures do
      expect(payload['sub']).to eq(user.to_global_id.to_s)
      expect(payload['gitlab']).to include('local_id' => user.id, 'organization_role' => 'member')
    end

    context 'when the user owns the organization' do
      let_it_be(:owner) { create(:user) }

      subject(:mint) { described_class.for_user(owner, organization: organization) }

      before_all do
        create(:organization_owner, organization: organization, user: owner)
      end

      it 'carries the owner role' do
        expect(payload['gitlab']['organization_role']).to eq('owner')
      end
    end

    context 'when the caller is not a user' do
      subject(:mint) { described_class.for_user(nil, organization: organization) }

      it 'refuses to mint' do
        expect { mint }.to raise_error(described_class::Refused)
      end
    end

    context 'when the user is not a member of the organization' do
      subject(:mint) { described_class.for_user(user, organization: create(:organization)) }

      it 'refuses to mint' do
        expect { mint }.to raise_error(described_class::NotAMemberError)
      end
    end

    context 'when the user is a composite identity service account' do
      let_it_be(:service_account) { create(:user, :ai_service_account) }

      subject(:mint) { described_class.for_user(service_account, organization: organization) }

      before_all do
        create(:organization_user, organization: organization, user: service_account)
      end

      it 'refuses to mint' do
        expect { mint }.to raise_error(described_class::CompositeIdentityError)
      end

      context 'when the user is the human the service account acts for in this request', :request_store do
        subject(:mint) { described_class.for_user(user, organization: organization) }

        before do
          ::Gitlab::Auth::Identity.new(service_account).link!(user)
        end

        it 'refuses to mint' do
          expect { mint }.to raise_error(described_class::CompositeIdentityError)
        end
      end
    end

    context 'with a personal agent' do
      let_it_be(:agent) { create(:user, :personal_agent, provisioned_by_user: user) }

      before_all do
        create(:organization_user, organization: organization, user: agent)
      end

      context 'when the user is the agent' do
        subject(:mint) { described_class.for_user(agent, organization: organization) }

        it 'refuses to mint' do
          expect { mint }.to raise_error(described_class::CompositeIdentityError)
        end
      end

      context 'when the user is the owner the agent acts for in this request', :request_store do
        before do
          ::Gitlab::Auth::Identity.new(agent).link!(user)
        end

        it 'refuses to mint' do
          expect { mint }.to raise_error(described_class::CompositeIdentityError)
        end
      end

      context 'when the user is the owner and the agent is not acting', :request_store do
        it 'mints' do
          expect(payload['sub']).to eq(user.to_global_id.to_s)
        end
      end
    end
  end

  describe '.for_fetch' do
    subject(:mint) { described_class.for_fetch(organization: organization) }

    let(:payload) { decode(mint) }
    let(:mint_again) { described_class.for_fetch(organization: organization) }
    let(:admin_bot) { ::Users::Internal.in_organization(organization).admin_bot }

    it_behaves_like 'a Policy Platform token'

    it 'adds the read audience, so the service admits it on reads only' do
      expect(payload['aud']).to eq(%w[gitlab-policy-platform gitlab-policy-platform-read])
    end

    it "signs as the organization's admin bot", :aggregate_failures do
      expect(payload['sub']).to eq(admin_bot.to_global_id.to_s)
      expect(payload['gitlab']['local_id']).to eq(admin_bot.id)
    end

    it 'does not claim admin mode, which the service does not require' do
      expect(payload['gitlab']).not_to have_key('admin_mode')
    end

    context 'when the admin bot is not a member of the organization' do
      before do
        Organizations::OrganizationUser.where(user: admin_bot, organization: organization).delete_all
      end

      it 'refuses to mint' do
        expect { mint }.to raise_error(described_class::NotAMemberError)
      end
    end
  end
end
