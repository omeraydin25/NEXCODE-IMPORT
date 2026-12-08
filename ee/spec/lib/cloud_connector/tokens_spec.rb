# frozen_string_literal: true

require 'spec_helper'

RSpec.describe CloudConnector::Tokens, feature_category: :system_access do
  describe '.get' do
    let(:resource) { build(:user) }
    let(:token_string) { 'ABCDEF' }
    let(:extra_claims) { {} }
    let(:feature_setting) { nil }

    subject(:encoded_token) do
      described_class.get(
        unit_primitive: unit_primitive,
        resource: resource,
        extra_claims: extra_claims,
        feature_setting: feature_setting
      )
    end

    before do
      # "Defuse" all counter calls so as not to pollute the tmp folder with metric data.
      allow(::Gitlab::Metrics).to receive(:counter).and_return(Gitlab::Metrics::NullMetric.instance)
    end

    shared_examples 'uses TokenLoader to obtain a token' do
      let(:token_provider) { instance_double(described_class::TokenLoader, token: token_string) }

      before do
        allow(described_class::TokenLoader).to receive(:new).and_return(token_provider)
      end

      it 'returns the token from TokenLoader' do
        expect(encoded_token).to eq(token_string)
      end
    end

    shared_examples 'uses self-signed path' do
      let_it_be(:jwk) { build(:cloud_connector_keys).to_jwk }
      let_it_be(:add_on_purchase) { build(:gitlab_subscription_add_on_purchase, :duo_pro, :self_managed, :active) }

      before do
        allow_next_instance_of(described_class::TokenIssuer) do |issuer|
          allow(issuer).to receive(:token).and_return(token_string)
        end

        allow(CloudConnector::CachingKeyLoader).to receive(:private_jwk).and_return(jwk)
      end

      it 'returns a self-signed token' do
        expect(encoded_token).to eq(token_string)
      end
    end

    shared_context 'with stubbed signing key' do
      let_it_be(:jwk) { build(:cloud_connector_keys).to_jwk }

      before do
        allow(CloudConnector::CachingKeyLoader).to receive(:private_jwk).and_return(jwk)
      end
    end

    shared_examples 'issues token with identity claims' do
      include_context 'with stubbed signing key'

      it 'passes the verified user identity claims to the TokenIssuer' do
        expect_next_instance_of(described_class::TokenIssuer) do |issuer|
          expect(issuer).to receive(:token) do
            expect(issuer.send(:extra_claims)).to include(
              gitlab_user_id: resource.id,
              gitlab_global_user_id: Gitlab::GlobalAnonymousId.user_id(resource),
              gitlab_subject_type: resource.user_type.to_s,
              gitlab_billing_subject_id: resource.id,
              gitlab_billing_subject_global_user_id: Gitlab::GlobalAnonymousId.user_id(resource)
            )
            token_string
          end
        end

        expect(encoded_token).to eq(token_string)
      end
    end

    shared_examples 'issues token without identity claims' do
      include_context 'with stubbed signing key'

      it 'omits the user identity claims' do
        expect_next_instance_of(described_class::TokenIssuer) do |issuer|
          expect(issuer).to receive(:token) do
            expect(issuer.send(:extra_claims)).not_to include(
              :gitlab_user_id, :gitlab_global_user_id, :gitlab_subject_type,
              :gitlab_billing_subject_id, :gitlab_billing_subject_global_user_id
            )
            token_string
          end
        end

        expect(encoded_token).to eq(token_string)
      end
    end

    context 'when self-signed tokens are globally enabled via SaaS feature flag' do
      before do
        stub_saas_features(cloud_connector_self_signed_tokens: true)
      end

      let(:unit_primitive) { :complete_code }

      it_behaves_like 'uses self-signed path'
      it_behaves_like 'issues token with identity claims'

      context 'with nil unit primitive' do
        let(:unit_primitive) { nil }

        it_behaves_like 'uses self-signed path'
      end

      context 'when the resource is not a user' do
        let(:resource) { :instance }

        it_behaves_like 'uses self-signed path'
        it_behaves_like 'issues token without identity claims'
      end

      context 'with real add-on purchase for duo_pro', :with_cloud_connector do
        let_it_be(:cloud_connector_key) { create(:cloud_connector_keys) }
        let_it_be(:add_on_purchase) do
          create(:gitlab_subscription_add_on_purchase, :duo_pro, :self_managed, :active)
        end

        let(:resource) { :instance }

        it 'includes unit primitive scope when add-on name is normalized from code_suggestions to duo_pro' do
          token = described_class.get(unit_primitive: unit_primitive, resource: resource)
          decoded = JWT.decode(token, nil, false).first

          expect(decoded['scopes']).to include('complete_code')
        end
      end

      context 'with a real user resource', :with_cloud_connector do
        let_it_be(:cloud_connector_key) { create(:cloud_connector_keys) }
        let_it_be(:add_on_purchase) do
          create(:gitlab_subscription_add_on_purchase, :duo_pro, :self_managed, :active)
        end

        let(:resource) { create(:user) }

        it 'binds the verified user identity claims matching the CloudConnector headers' do
          token = described_class.get(unit_primitive: unit_primitive, resource: resource)
          decoded = JWT.decode(token, nil, false).first

          expected_headers = ::CloudConnector.ai_headers(resource)

          expect(decoded['gitlab_user_id']).to eq(resource.id)
          expect(decoded['gitlab_user_id'].to_s).to eq(expected_headers['x-gitlab-user-id'])
          expect(decoded['gitlab_global_user_id']).to eq(expected_headers['x-gitlab-global-user-id'])
          expect(decoded['gitlab_subject_type']).to eq(expected_headers['x-gitlab-subject-type'])
          expect(decoded['gitlab_billing_subject_id'].to_s).to eq(expected_headers['x-gitlab-billing-subject-id'])
          expect(decoded['gitlab_billing_subject_global_user_id'])
            .to eq(expected_headers['x-gitlab-billing-subject-global-user-id'])
        end

        it 'does not let extra_claims override the identity claims' do
          token = described_class.get(unit_primitive: unit_primitive, resource: resource,
            extra_claims: { gitlab_user_id: non_existing_record_id, gitlab_subject_type: 'service_account',
                            gitlab_billing_subject_id: non_existing_record_id,
                            gitlab_billing_subject_global_user_id: 'forged' })
          decoded = JWT.decode(token, nil, false).first

          expect(decoded['gitlab_user_id']).to eq(resource.id)
          expect(decoded['gitlab_subject_type']).to eq(resource.user_type.to_s)
          expect(decoded['gitlab_billing_subject_id']).to eq(resource.id)
          expect(decoded['gitlab_billing_subject_global_user_id']).to eq(Gitlab::GlobalAnonymousId.user_id(resource))
        end

        context 'when a distinct subject is passed' do
          it 'derives gitlab_subject_type from the subject, matching the CloudConnector headers',
            :aggregate_failures do
            service_account = create(:user, :service_account)
            token = described_class.get(unit_primitive: unit_primitive, resource: resource, subject: service_account)
            decoded = JWT.decode(token, nil, false).first

            expected_headers = ::CloudConnector.ai_headers(resource, subject: service_account)

            expect(decoded['gitlab_user_id']).to eq(resource.id)
            expect(decoded['gitlab_global_user_id']).to eq(expected_headers['x-gitlab-global-user-id'])
            expect(decoded['gitlab_subject_type']).to eq('service_account')
            expect(decoded['gitlab_subject_type']).to eq(expected_headers['x-gitlab-subject-type'])
            expect(decoded['gitlab_billing_subject_id']).to eq(service_account.id)
            expect(decoded['gitlab_billing_subject_id'].to_s).to eq(expected_headers['x-gitlab-billing-subject-id'])
            expect(decoded['gitlab_billing_subject_global_user_id'])
              .to eq(expected_headers['x-gitlab-billing-subject-global-user-id'])
          end

          context 'when the subject is not an instance of User' do
            it 'falls back to the resource user type instead of a blank claim', :aggregate_failures do
              token = described_class.get(unit_primitive: unit_primitive, resource: resource, subject: :instance)
              decoded = JWT.decode(token, nil, false).first

              expect(decoded['gitlab_user_id']).to eq(resource.id)
              expect(decoded['gitlab_subject_type']).to eq(resource.user_type.to_s)
              expect(decoded['gitlab_subject_type']).not_to be_blank
              expect(decoded['gitlab_billing_subject_id']).to eq(resource.id)
            end
          end

          context 'when the subject is nil' do
            it 'falls back to the resource user type instead of a blank claim', :aggregate_failures do
              token = described_class.get(unit_primitive: unit_primitive, resource: resource, subject: nil)
              decoded = JWT.decode(token, nil, false).first

              expect(decoded['gitlab_user_id']).to eq(resource.id)
              expect(decoded['gitlab_subject_type']).to eq(resource.user_type.to_s)
              expect(decoded['gitlab_subject_type']).not_to be_blank
              expect(decoded['gitlab_billing_subject_id']).to eq(resource.id)
            end
          end
        end
      end
    end

    context 'when feature_setting is self_hosted' do
      let(:unit_primitive) { :invalid_unit_primitive }
      let_it_be(:feature_setting) { create(:ai_feature_setting, feature: :code_generations, provider: :self_hosted) }

      it_behaves_like 'uses self-signed path'
    end

    context 'when unit_primitive is :self_hosted_models' do
      let(:unit_primitive) { :self_hosted_models }

      it_behaves_like 'uses self-signed path'
    end

    context 'when self_hosted model is configured for the feature' do
      let(:unit_primitive) { :observability_all }

      before do
        feature_obj = instance_double(Ai::FeatureSetting, self_hosted?: true)
        allow(Ai::FeatureSetting).to receive(:feature_for_unit_primitive).with(unit_primitive).and_return(feature_obj)
      end

      it_behaves_like 'uses self-signed path'
    end

    context 'when environment variable is set' do
      let(:unit_primitive) { :observability_all }

      before do
        stub_env('CLOUD_CONNECTOR_SELF_SIGN_TOKENS', 'true')
      end

      it_behaves_like 'uses self-signed path'
    end

    context 'when none of the self-signing conditions are met' do
      context 'and feature_for_unit_primitive returns nil' do
        let(:unit_primitive) { :observability_all }

        before do
          allow(Ai::FeatureSetting).to receive(:feature_for_unit_primitive).with(unit_primitive).and_return(nil)
        end

        it_behaves_like 'uses TokenLoader to obtain a token'
      end

      context 'and feature_setting is not self_hosted' do
        let(:unit_primitive) { :observability_all }
        let(:feature_setting) { instance_double(Ai::FeatureSetting, self_hosted?: false) }

        before do
          allow(Ai::FeatureSetting).to receive(:feature_for_unit_primitive).with(unit_primitive).and_return(nil)
        end

        it_behaves_like 'uses TokenLoader to obtain a token'
      end

      context 'and unit_primitive is unknown' do
        let(:unit_primitive) { :unknown }

        it_behaves_like 'uses TokenLoader to obtain a token'
      end
    end
  end

  describe '.cloud_connector_token' do
    it 'delegates to TokenLoader and returns its token' do
      token_string = 'ABCDEF'
      token_provider = instance_double(described_class::TokenLoader, token: token_string)

      allow(described_class::TokenLoader).to receive(:new).and_return(token_provider)

      expect(described_class.cloud_connector_token).to eq(token_string)
    end
  end

  describe '.cloud_connector_instance_uid' do
    let(:instance_uid) { 'a3c1b8e2-8ea1-4a3f-9c1a-2d7b6f2c9e11' }
    let(:token_claims) { { 'gitlab_instance_uid' => instance_uid, 'exp' => 1.hour.from_now.to_i } }
    let(:token) { JWT.encode(token_claims, nil, 'none') }

    subject(:uid) { described_class.cloud_connector_instance_uid }

    before do
      Gitlab::ProcessMemoryCache.cache_backend.delete(described_class::INSTANCE_UID_CACHE_KEY)
      allow(described_class).to receive(:cloud_connector_token).and_return(token)
    end

    it { is_expected.to eq(instance_uid) }

    it 'reads the token once within the cache TTL' do
      2.times { described_class.cloud_connector_instance_uid }

      expect(described_class).to have_received(:cloud_connector_token).once
    end

    context 'when the token has no gitlab_instance_uid claim' do
      let(:token_claims) { { 'exp' => 1.hour.from_now.to_i } }

      it { is_expected.to be_nil }
    end

    context 'when no token is available' do
      let(:token) { nil }

      it { is_expected.to be_nil }

      it 'does not cache the missing uid' do
        2.times { described_class.cloud_connector_instance_uid }

        expect(described_class).to have_received(:cloud_connector_token).twice
      end
    end

    context 'when the token cannot be decoded' do
      let(:token) { 'not-a-jwt' }

      it 'reports the error and returns nil' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(an_instance_of(JWT::DecodeError), hash_including(message: a_string_including('Cloud Connector token')))

        expect(uid).to be_nil
      end
    end
  end

  describe '.well_formed_cloud_connector_token?' do
    subject { described_class.well_formed_cloud_connector_token?(token) }

    context 'when the token decodes as a JWT' do
      let(:token) { JWT.encode({ 'exp' => 1.hour.from_now.to_i }, nil, 'none') }

      it { is_expected.to be(true) }
    end

    context 'when the token is not JWT-shaped' do
      let(:token) { 'not-a-jwt' }

      it { is_expected.to be(false) }
    end

    context 'when the token is blank' do
      let(:token) { '' }

      it { is_expected.to be(false) }
    end
  end
end
