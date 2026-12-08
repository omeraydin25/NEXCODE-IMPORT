# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::Ai::DuoWorkflows::CreateOauthAccessTokenService, feature_category: :duo_agent_platform do
  describe '#execute' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:user) { create(:user, organizations: [organization]) }

    subject(:execute) do
      described_class.new(current_user: user, organization: organization).execute
    end

    before do
      stub_saas_features(duo_workflow: true)
      stub_feature_flags(duo_workflow_use_token_issuer: false)
    end

    context 'when the duo workflow oauth application already exists' do
      let_it_be(:oauth_application) do
        create(
          :oauth_application,
          owner: nil,
          id: application_settings.duo_workflow_oauth_application_id,
          scopes: [:ai_workflows, :mcp, :ai_features]
        )
      end

      before do
        stub_application_setting({ duo_workflow_oauth_application_id: oauth_application.id })
      end

      context 'when the user does not have a valid oauth access token' do
        shared_examples 'creates a new oauth access token for the duo workflow oauth app' do
          it 'creates a new oauth access token for the duo workflow oauth app' do
            expect(oauth_application).not_to receive(:update!)

            expect { execute }.to change { OauthAccessToken.count }.by(1)
            token = execute[:oauth_access_token]
            expect(token.resource_owner_id).to eq user.id
            expect(token.application).to eq oauth_application
            expect(token.scopes).to contain_exactly('mcp', 'ai_workflows', 'ai_features')
            expect(oauth_application.reload.scopes).to contain_exactly('mcp', 'ai_workflows', 'ai_features')
            expect(token.expires_in).to eq(::Ai::DuoWorkflows::WorkloadCredential::EXPIRES_IN.to_i)
          end
        end

        context 'when oauth token has expired' do
          before do
            create_expired_token
          end

          it_behaves_like 'creates a new oauth access token for the duo workflow oauth app'
        end

        context 'when oauth token is not present' do
          it_behaves_like 'creates a new oauth access token for the duo workflow oauth app'
        end
      end

      context 'with a workflow ID' do
        it 'adds a scope naming the workflow' do
          token = described_class.new(current_user: user, organization: organization, workflow_id: 42)
            .execute[:oauth_access_token]

          expect(token.scopes).to contain_exactly('mcp', 'ai_workflows', 'ai_features', 'duo_workflow:42')
          expect(oauth_application.reload.scopes).to contain_exactly('mcp', 'ai_workflows', 'ai_features')
        end
      end

      context 'when the user already has an oauth access token' do
        it 'creates a new oauth access token' do
          described_class.new(current_user: user, organization: organization).execute

          expect { execute }.to change { OauthAccessToken.count }.by(1)
        end
      end

      context 'when the application is missing mcp scope' do
        let_it_be(:oauth_application) do
          create(
            :oauth_application, owner: nil, scopes: [:ai_workflows],
            id: application_settings.duo_workflow_oauth_application_id
          )
        end

        it 'updates the scopes to contain it' do
          expect { execute }.to change { OauthAccessToken.count }.by(1)
          token = execute[:oauth_access_token]
          expect(token.resource_owner_id).to eq user.id
          expect(token.application).to eq oauth_application
          expect(token.scopes).to contain_exactly('mcp', 'ai_workflows')
          expect(oauth_application.reload.scopes).to contain_exactly('mcp', 'ai_workflows')
        end
      end
    end

    context 'when workflow_definition exists' do
      subject(:execute) do
        described_class.new(current_user: user, organization: organization, workflow_definition: workflow_definition)
          .execute
      end

      context 'when workflow_definition is chat' do
        let(:workflow_definition) { 'chat' }

        it 'creates token' do
          expect { execute }.to change { OauthAccessToken.count }.by(1)
        end
      end

      context 'when workflow_definition is software_developer' do
        let(:workflow_definition) { 'software_developer' }

        it 'creates token when duo_workflow feature flag is enabled' do
          expect { execute }.to change { OauthAccessToken.count }.by(1)
        end
      end
    end

    shared_examples 'creates a new doorkeeper oauth application' do
      it 'creates a new doorkeeper oauth application' do
        expect(::Gitlab::CurrentSettings).to receive(:expire_current_application_settings).and_call_original
        expect { execute }.to change { Authn::OauthApplication.count }.by(1)

        application = Authn::OauthApplication.last

        expect(application_settings.duo_workflow_oauth_application_id).to eq(application.id)
        expect(application.scopes).to contain_exactly('mcp', 'ai_workflows')
      end
    end

    context 'when the duo workflow oauth application does not already exists' do
      it_behaves_like 'creates a new doorkeeper oauth application'
    end

    context 'when duo_workflow_use_token_issuer is enabled', :saas_duo_stateless_access_tokens do
      let_it_be(:cloud_connector_key) { create(:cloud_connector_keys) }

      before do
        stub_feature_flags(duo_workflow_use_token_issuer: user)
        allow(::CloudConnector::CachingKeyLoader).to receive(:private_jwk).and_return(cloud_connector_key.to_jwk)
        allow(::CloudConnector::Keys).to receive(:valid).and_return([cloud_connector_key])
      end

      it 'returns success without creating an OAuth application or token' do
        expect { execute }.to not_change { OauthAccessToken.count }.and not_change { Authn::OauthApplication.count }
        expect(execute).to be_success
      end

      it 'returns a plaintext JWT prefixed as a StatelessAccessToken', :freeze_time do
        result = execute[:oauth_access_token]

        expect(result.plaintext_token).to start_with(::Authn::Tokens::StatelessAccessToken::TOKEN_PREFIX)
        expect(result.expires_in).to eq(described_class::TOKEN_EXPIRES_IN.to_i)
        expect(result.expires_at).to eq(described_class::TOKEN_EXPIRES_IN.from_now)
      end

      it 'sets sub to the current_user and carries no identities (non-composite flow)' do
        decoded = ::Authn::Tokens::StatelessAccessToken.from_jwt(execute[:oauth_access_token].plaintext_token)

        expect(decoded.user).to eq(user)
        expect(decoded.identity_user).to be_nil
        expect(decoded.scopes.to_a).to contain_exactly('ai_workflows', 'mcp')
      end

      it 'adds a scope naming the workflow when given a workflow ID' do
        result = described_class.new(current_user: user, organization: organization, workflow_id: 42).execute
        decoded = ::Authn::Tokens::StatelessAccessToken.from_jwt(result[:oauth_access_token].plaintext_token)

        expect(decoded.scopes.to_a).to contain_exactly('ai_workflows', 'mcp', 'duo_workflow:42')
      end

      context 'when not on GitLab.com' do
        before do
          stub_saas_features(duo_stateless_access_tokens: false)
        end

        it 'issues an OAuth token' do
          expect(execute[:oauth_access_token]).to be_a(OauthAccessToken)
        end
      end

      context 'when no Cloud Connector signing key is configured' do
        before do
          allow(::CloudConnector::Keys).to receive(:valid).and_return([])
        end

        it 'falls back to a real OAuth token instead of failing' do
          expect(execute).to be_success

          token = execute[:oauth_access_token]
          expect(token).to be_a(OauthAccessToken)
          expect(token.application).to eq(Authn::OauthApplication.last)
        end
      end
    end

    context 'when the duo workflow oauth application is deleted' do
      before do
        application_settings.update!(duo_workflow_oauth_application_id: non_existing_record_id)
      end

      it_behaves_like 'creates a new doorkeeper oauth application'
    end

    def application_settings
      ::Gitlab::CurrentSettings.writable_application_settings
    end

    def create_expired_token
      OauthAccessToken.create!(
        application_id: oauth_application.id,
        expires_in: -2.seconds,
        resource_owner_id: user.id,
        token: Doorkeeper::OAuth::Helpers::UniqueToken.generate,
        organization: organization,
        scopes: oauth_application.scopes.to_s
      )
    end
  end
end
