# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Authn::AgnosticTokenIdentifier, feature_category: :system_access do
  shared_examples 'supported token type' do
    describe '#initialize' do
      it 'finds the correct revocable token type' do
        expect(token).to be_instance_of(token_type)
      end

      it 'detects whether the value is a token' do
        expect(described_class.token?(plaintext)).to be token?
      end
    end
  end

  using RSpec::Parameterized::TableSyntax

  let_it_be_with_reload(:user) { create(:user) }
  let_it_be(:deploy_token) { create(:deploy_token).token }
  let_it_be(:feed_token) { user.feed_token }
  let_it_be(:personal_access_token) { create(:personal_access_token, user: user).token }
  let_it_be(:impersonation_token) { create(:personal_access_token, :impersonation, user: user).token }
  let_it_be(:oauth_application_secret) { create(:oauth_application).plaintext_secret }
  let_it_be(:cluster_agent_token) { create(:cluster_agent_token, token_encrypted: nil).token }
  let_it_be(:runner_authentication_token) { create(:ci_runner, registration_type: :authenticated_user).token }
  let_it_be(:runner_registration_token) { "#{::RunnersTokenPrefixable::RUNNERS_TOKEN_PREFIX}sometoken" }
  let_it_be(:ci_trigger_token) { create(:ci_trigger, project: create(:project, maintainers: [user])).token }
  let_it_be(:feature_flags_client_token) { create(:operations_feature_flags_client).token }
  let_it_be(:gitlab_session) { '_gitlab_session=session_id' }
  let_it_be(:incoming_email_token) { user.incoming_email_token }

  subject(:token) { described_class.token_for(plaintext, :secret_detection) }

  context 'with supported token types' do
    where(:plaintext, :token_type, :token?) do
      ref(:personal_access_token)       | ::Authn::Tokens::PersonalAccessToken        | true
      ref(:impersonation_token)         | ::Authn::Tokens::PersonalAccessToken        | true
      ref(:feed_token)                  | ::Authn::Tokens::FeedToken                  | true
      ref(:deploy_token)                | ::Authn::Tokens::DeployToken                | true
      ref(:oauth_application_secret)    | ::Authn::Tokens::OauthApplicationSecret     | true
      ref(:cluster_agent_token)         | ::Authn::Tokens::ClusterAgentToken          | true
      ref(:runner_authentication_token) | ::Authn::Tokens::RunnerAuthenticationToken  | true
      ref(:runner_registration_token)   | ::Authn::Tokens::RunnerRegistrationToken    | true
      ref(:ci_trigger_token)            | ::Authn::Tokens::CiTriggerToken             | true
      ref(:feature_flags_client_token)  | ::Authn::Tokens::FeatureFlagsClientToken    | true
      ref(:gitlab_session)              | ::Authn::Tokens::GitlabSession              | true
      ref(:incoming_email_token)        | ::Authn::Tokens::IncomingEmailToken         | true
      'unsupported'                     | NilClass                                    | false
    end

    with_them do
      context 'with default instance prefix' do
        it_behaves_like 'supported token type'
      end

      context 'with custom instance prefix' do
        let_it_be(:instance_prefix) { 'instanceprefix' }

        before do
          stub_application_setting(instance_token_prefix: instance_prefix)
        end

        # this will make sure that we find old tokens with the default instance prefix,
        # even if we have configured a custom one:
        it_behaves_like 'supported token type'
      end

      context 'with feature flag custom_prefix_for_all_token_types disabled' do
        before do
          stub_feature_flags(custom_prefix_for_all_token_types: false)
        end

        it_behaves_like 'supported token type'
      end
    end
  end

  context 'when the personal access token prefix is a prefix of the instance token prefix' do
    def with_overlapping_prefixes
      RSpec::Mocks.with_temporary_scope do
        stub_application_setting(instance_token_prefix: 'ACME', personal_access_token_prefix: 'ACME')

        yield
      end
    end

    let_it_be(:acme_deploy_token) { with_overlapping_prefixes { create(:deploy_token).token } }
    let_it_be(:acme_feed_token) { with_overlapping_prefixes { create(:user).feed_token } }
    let_it_be(:acme_incoming_email_token) { with_overlapping_prefixes { create(:user).incoming_email_token } }
    let_it_be(:acme_oauth_application_secret) do
      with_overlapping_prefixes { create(:oauth_application).plaintext_secret }
    end

    let_it_be(:acme_cluster_agent_token) do
      with_overlapping_prefixes { create(:cluster_agent_token, token_encrypted: nil).token }
    end

    let_it_be(:acme_runner_authentication_token) do
      with_overlapping_prefixes { create(:ci_runner, registration_type: :authenticated_user).token }
    end

    let_it_be(:acme_ci_trigger_token) do
      with_overlapping_prefixes { create(:ci_trigger, project: create(:project)).token }
    end

    let_it_be(:acme_feature_flags_client_token) do
      with_overlapping_prefixes { create(:operations_feature_flags_client).token }
    end

    let_it_be(:acme_personal_access_token) { with_overlapping_prefixes { create(:personal_access_token).token } }

    before do
      stub_application_setting(instance_token_prefix: 'ACME', personal_access_token_prefix: 'ACME')
    end

    where(:plaintext, :token_type) do
      ref(:acme_deploy_token)                | ::Authn::Tokens::DeployToken
      ref(:acme_feed_token)                  | ::Authn::Tokens::FeedToken
      ref(:acme_incoming_email_token)        | ::Authn::Tokens::IncomingEmailToken
      ref(:acme_oauth_application_secret)    | ::Authn::Tokens::OauthApplicationSecret
      ref(:acme_cluster_agent_token)         | ::Authn::Tokens::ClusterAgentToken
      ref(:acme_runner_authentication_token) | ::Authn::Tokens::RunnerAuthenticationToken
      ref(:acme_ci_trigger_token)            | ::Authn::Tokens::CiTriggerToken
      ref(:acme_feature_flags_client_token)  | ::Authn::Tokens::FeatureFlagsClientToken
      ref(:acme_personal_access_token)       | ::Authn::Tokens::PersonalAccessToken
      # Minted with the custom personal access token prefix before the instance prefix was set
      'ACMEabcdefgh12345678'                 | ::Authn::Tokens::PersonalAccessToken
    end

    with_them do
      it 'identifies the token by its own type' do
        expect(plaintext).to start_with('ACME')
        expect(token).to be_instance_of(token_type)
      end
    end
  end

  context 'with CI Job tokens' do
    let(:plaintext) { create(:ci_build, status: status).token }
    let(:token_type) { ::Authn::Tokens::CiJobToken }

    before do
      rsa_key = OpenSSL::PKey::RSA.generate(3072).to_s
      stub_application_setting(ci_jwt_signing_key: rsa_key)
    end

    context 'when job is running' do
      let(:status) { :running }

      it_behaves_like 'supported token type' do
        let(:token?) { true }
      end
    end

    context 'when job is not running' do
      let(:plaintext) do
        job = create(:ci_build, status: :running)
        job.token.tap { job.update!(status: :success) }
      end

      it_behaves_like 'supported token type' do
        let(:token?) { true }
      end
    end
  end
end
