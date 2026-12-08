# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::AiGateway, feature_category: :system_access do
  let(:url) { 'http://ai-gateway.example.com:5052' }
  let(:namespace_ids) { [1, 2, 3] }
  let(:enablement_type) { 'add_on' }
  let(:auth_response) do
    instance_double(Ai::UserAuthorizable::Response, namespace_ids: namespace_ids, enablement_type: enablement_type)
  end

  describe '.url' do
    context 'when ai_gateway_url setting is set' do
      before do
        stub_application_setting(ai_gateway_url: url)
      end

      it 'returns the setting value' do
        expect(described_class.url).to eq(url)
      end
    end

    context 'when ai_gateway_url setting is not set' do
      before do
        stub_application_setting(ai_gateway_url: nil)
      end

      context 'when DEVELOPMENT_AI_GATEWAY_URL is set' do
        before do
          stub_env('DEVELOPMENT_AI_GATEWAY_URL', 'http://dev-gateway.com')
        end

        it 'returns the development url via cloud_connector_url' do
          expect(described_class.url).to eq('http://dev-gateway.com')
        end
      end

      context 'when DEVELOPMENT_AI_GATEWAY_URL is set with a trailing slash' do
        before do
          stub_env('DEVELOPMENT_AI_GATEWAY_URL', 'http://dev-gateway.com/')
        end

        it 'returns the development url without trailing slash' do
          expect(described_class.url).to eq('http://dev-gateway.com')
        end
      end

      context 'when DEVELOPMENT_AI_GATEWAY_URL is not set' do
        before do
          stub_env('DEVELOPMENT_AI_GATEWAY_URL', nil)
          allow(::CloudConnector::Config).to receive(:base_url).and_return(url)
        end

        it 'returns the cloud connector url' do
          expect(described_class.url).to eq("#{url}/ai")
        end
      end
    end
  end

  describe '.cloud_connector_url' do
    let(:url) { 'http://example.com' }

    context 'when DEVELOPMENT_AI_GATEWAY_URL is set' do
      before do
        stub_env('DEVELOPMENT_AI_GATEWAY_URL', 'http://dev-gateway.com')
      end

      it 'returns the development url' do
        expect(described_class.cloud_connector_url).to eq('http://dev-gateway.com')
      end
    end

    context 'when DEVELOPMENT_AI_GATEWAY_URL is not set' do
      before do
        stub_env('DEVELOPMENT_AI_GATEWAY_URL', nil)
      end

      it 'returns the cloud connector url' do
        allow(::CloudConnector::Config).to receive(:base_url).and_return(url)

        expect(described_class.cloud_connector_url).to eq("#{url}/ai")
      end
    end
  end

  describe '.self_hosted_url' do
    context 'when ai_gateway_url setting is set' do
      it 'returns the setting value' do
        stub_application_setting(ai_gateway_url: url)

        expect(described_class.self_hosted_url).to eq(url)
      end
    end

    context 'when ai_gateway_url setting has a trailing slash' do
      it 'returns the url without trailing slash' do
        stub_application_setting(ai_gateway_url: "#{url}/")

        expect(described_class.self_hosted_url).to eq(url)
      end
    end

    context 'when ai_gateway_url setting is not set' do
      it 'returns nil' do
        stub_application_setting(ai_gateway_url: nil)

        expect(described_class.self_hosted_url).to be_nil
      end
    end
  end

  describe '.timeout' do
    context 'when ai_gateway_timeout_seconds is set' do
      it 'returns the configured timeout in seconds' do
        stub_application_setting(ai_gateway_timeout_seconds: 120)

        expect(described_class.timeout).to eq(120.seconds)
      end
    end

    context 'when ai_gateway_timeout_seconds is not set' do
      it 'returns the default timeout of 120 seconds' do
        stub_application_setting(ai_gateway_timeout_seconds: nil)

        expect(described_class.timeout).to eq(120.seconds)
      end
    end
  end

  describe '.has_self_hosted_ai_gateway?' do
    subject(:has_self_hosted_ai_gateway) { described_class.has_self_hosted_ai_gateway? }

    context 'when AI Gateway url is set' do
      before do
        stub_application_setting(ai_gateway_url: url)
      end

      it { is_expected.to be(true) }
    end

    context  'when AI Gateway url is not set' do
      before do
        stub_application_setting(ai_gateway_url: nil)
      end

      it { is_expected.to be(false) }
    end
  end

  describe '.no_cloud_connector_token?' do
    let(:vendored_setting) { build(:ai_feature_setting, feature: :duo_chat, provider: :vendored) }
    let(:self_hosted_setting) { build(:ai_feature_setting, feature: :duo_chat) }

    before do
      stub_application_setting(ai_gateway_url: url)
    end

    context 'when the instance is on an offline cloud license' do
      before do
        create_current_license(cloud_licensing_enabled: true, offline_cloud_licensing_enabled: true)
      end

      it 'is true for a vendored feature setting, or when told the route is vendored', :aggregate_failures do
        expect(described_class.no_cloud_connector_token?(vendored_setting)).to be(true)
        expect(described_class.no_cloud_connector_token?(nil, vendored: true)).to be(true)
      end

      it 'is false for a self-hosted feature setting' do
        expect(described_class.no_cloud_connector_token?(self_hosted_setting)).to be(false)
      end

      it 'is true for an absent feature setting whose unit primitive has no self-hosted feature setting',
        :aggregate_failures do
        expect(described_class.no_cloud_connector_token?(nil)).to be(true)
        expect(described_class.no_cloud_connector_token?(nil, unit_primitive: :duo_classic_chat)).to be(true)
        expect(described_class.no_cloud_connector_token?(nil, unit_primitive: :ai_gateway_model_provider_proxy))
          .to be(true)
      end

      it 'is true for an absent feature setting whose unit primitive has a vendored feature setting' do
        create(:ai_feature_setting, feature: :duo_chat, provider: :vendored)

        expect(described_class.no_cloud_connector_token?(nil, unit_primitive: :duo_classic_chat)).to be(true)
      end

      it 'is false for an absent feature setting whose unit primitive has a self-hosted feature setting',
        :aggregate_failures do
        create(:ai_feature_setting, feature: :duo_chat)

        expect(described_class.no_cloud_connector_token?(nil, unit_primitive: :duo_classic_chat)).to be(false)
        expect(described_class.no_cloud_connector_token?(nil, unit_primitive: 'duo_classic_chat')).to be(false)
      end

      it 'is false for a unit primitive whose token is always self-signed, given as a symbol or a string',
        :aggregate_failures do
        expect(described_class.no_cloud_connector_token?(nil, unit_primitive: :self_hosted_models)).to be(false)
        expect(described_class.no_cloud_connector_token?(nil, unit_primitive: 'self_hosted_models')).to be(false)
      end

      context 'and tokens are self-signed by the environment' do
        before do
          stub_env('CLOUD_CONNECTOR_SELF_SIGN_TOKENS', '1')
        end

        it 'is false for an absent feature setting, and true for a vendored one', :aggregate_failures do
          expect(described_class.no_cloud_connector_token?(nil)).to be(false)
          expect(described_class.no_cloud_connector_token?(vendored_setting)).to be(true)
        end
      end

      context 'and no AI Gateway URL is set' do
        where(ai_gateway_url: [nil, ''])

        with_them do
          before do
            stub_application_setting(ai_gateway_url: ai_gateway_url)
          end

          it 'is true whatever the feature setting', :aggregate_failures do
            expect(described_class.no_cloud_connector_token?(self_hosted_setting)).to be(true)
            expect(described_class.no_cloud_connector_token?(nil)).to be(true)
          end
        end
      end

      context 'and DEVELOPMENT_AI_GATEWAY_URL is set' do
        before do
          stub_env('DEVELOPMENT_AI_GATEWAY_URL', 'http://dev-gateway.com')
          stub_application_setting(ai_gateway_url: nil)
        end

        it 'is false with no AI Gateway URL set' do
          expect(described_class.no_cloud_connector_token?(nil)).to be(false)
        end

        it 'is false for a vendored route', :aggregate_failures do
          expect(described_class.no_cloud_connector_token?(vendored_setting)).to be(false)
          expect(described_class.no_cloud_connector_token?(nil, vendored: true)).to be(false)
        end
      end

      context 'and DEVELOPMENT_AI_GATEWAY_URL is empty' do
        before do
          stub_env('DEVELOPMENT_AI_GATEWAY_URL', '')
          stub_application_setting(ai_gateway_url: nil)
        end

        it 'is true' do
          expect(described_class.no_cloud_connector_token?(nil)).to be(true)
        end
      end
    end

    context 'when the instance is on an online cloud license' do
      before do
        create_current_license(cloud_licensing_enabled: true)
        stub_application_setting(ai_gateway_url: nil)
      end

      it 'is false', :aggregate_failures do
        expect(described_class.no_cloud_connector_token?(vendored_setting)).to be(false)
        expect(described_class.no_cloud_connector_token?(nil, vendored: true)).to be(false)
        expect(described_class.no_cloud_connector_token?(nil)).to be(false)
      end
    end

    context 'when the instance has no license' do
      before do
        allow(License).to receive(:current).and_return(nil)
        stub_application_setting(ai_gateway_url: nil)
      end

      it 'is false', :aggregate_failures do
        expect(described_class.no_cloud_connector_token?(vendored_setting)).to be(false)
        expect(described_class.no_cloud_connector_token?(nil)).to be(false)
      end
    end
  end

  describe 'resolving a request URL' do
    let(:cloud_url) { 'https://cloud.example.com' }
    let(:no_token_error) { Gitlab::AiGateway::NoCloudConnectorTokenError }
    let(:reason) do
      'An offline cloud license is not issued a cloud connector access token, so this ' \
        'request would reach the cloud connector without one.'
    end

    before do
      allow(::CloudConnector::Config).to receive(:base_url).and_return(cloud_url)
      stub_application_setting(ai_gateway_url: url)
    end

    describe '.request_url!' do
      let(:vendored_setting) { build(:ai_feature_setting, feature: :duo_chat, provider: :vendored) }
      let(:self_hosted_setting) { build(:ai_feature_setting, feature: :duo_chat) }

      context 'when the instance is on an online cloud license' do
        before do
          create_current_license(cloud_licensing_enabled: true)
        end

        it 'resolves the URL of each route', :aggregate_failures do
          expect(described_class.request_url!).to eq(url)
          expect(described_class.request_url!(self_hosted_setting)).to eq(url)
          expect(described_class.request_url!(vendored_setting)).to eq("#{cloud_url}/ai")
          expect(described_class.request_url!(nil, vendored: true, title: 'General Chat')).to eq("#{cloud_url}/ai")
        end
      end

      context 'when vendored: true is given' do
        let(:message) { 'title: or a unit_primitive: with a feature title is required with vendored: true' }

        it 'raises ArgumentError without a title or a unit primitive with one', :aggregate_failures do
          expect { described_class.request_url!(nil, vendored: true) }.to raise_error(ArgumentError, message)
          expect { described_class.request_url!(nil, vendored: true, title: '') }.to raise_error(ArgumentError, message)
          expect { described_class.request_url!(nil, vendored: true, unit_primitive: :unknown_unit_primitive) }
            .to raise_error(ArgumentError, message)
        end

        it 'does not raise with a title' do
          expect { described_class.request_url!(nil, vendored: true, title: 'General Chat') }.not_to raise_error
        end

        it 'does not raise with a unit primitive whose feature has a title' do
          expect { described_class.request_url!(nil, vendored: true, unit_primitive: :generate_embeddings_codebase) }
            .not_to raise_error
        end
      end

      context 'when the instance is on an offline cloud license' do
        let(:model_action) do
          'Assign a self-hosted model to the "General Chat" feature settings in your GitLab Duo settings'
        end

        let(:local_reason) do
          'An offline cloud license is not issued a cloud connector access token, so the Local AI Gateway would ' \
            'reject this request.'
        end

        before do
          create_current_license(cloud_licensing_enabled: true, offline_cloud_licensing_enabled: true)
        end

        it 'resolves the AI Gateway URL of a self-hosted route', :aggregate_failures do
          expect(described_class.request_url!(self_hosted_setting)).to eq(url)

          create(:ai_feature_setting, feature: :duo_chat)

          expect(described_class.request_url!(unit_primitive: :duo_classic_chat)).to eq(url)
        end

        it 'raises naming the feature of the unit primitive when no feature setting is self-hosted',
          :aggregate_failures do
          expect { described_class.request_url!(unit_primitive: :duo_classic_chat) }
            .to raise_error(no_token_error, "#{local_reason} #{model_action}")

          create(:ai_feature_setting, feature: :duo_chat, provider: :vendored)

          expect { described_class.request_url!(nil, unit_primitive: :duo_classic_chat) }
            .to raise_error(no_token_error, "#{local_reason} #{model_action}")
        end

        it 'raises naming the feature setting for a vendored feature setting' do
          expect { described_class.request_url!(vendored_setting) }
            .to raise_error(no_token_error, "#{reason} #{model_action}")
        end

        it 'raises naming the title given for a vendored route' do
          expect { described_class.request_url!(nil, vendored: true, title: 'General Chat') }
            .to raise_error(no_token_error, "#{reason} #{model_action}")
        end

        it 'names the feature setting when the title given is blank' do
          expect { described_class.request_url!(vendored_setting, vendored: false, title: '') }
            .to raise_error(no_token_error, "#{reason} #{model_action}")
        end

        it 'raises an error the AI Gateway client rescues as a connection error' do
          expect { described_class.request_url!(vendored_setting) }
            .to raise_error(Gitlab::Llm::AiGateway::Client::ConnectionError)
        end

        context 'and no AI Gateway URL is set' do
          before do
            stub_application_setting(ai_gateway_url: nil)
          end

          it 'raises naming the URL' do
            expect { described_class.request_url!(self_hosted_setting) }
              .to raise_error(no_token_error, "#{reason} Set the \"Local AI Gateway URL\" in your GitLab Duo settings")
          end

          it 'raises naming both settings for a vendored route, with the title given', :aggregate_failures do
            both = "#{reason} Set the \"Local AI Gateway URL\" and assign a self-hosted model to the " \
              "\"Code Embeddings\" feature settings in your GitLab Duo settings"

            expect { described_class.request_url!(nil, vendored: true, title: 'Code Embeddings') }
              .to raise_error(no_token_error, both)
            expect { described_class.request_url!(vendored_setting, title: 'Code Embeddings') }
              .to raise_error(no_token_error, both)
          end

          it 'raises naming both settings for a vendored route, with the title of the unit primitive' do
            expect { described_class.request_url!(nil, vendored: true, unit_primitive: 'generate_embeddings_codebase') }
              .to raise_error(no_token_error, "#{reason} Set the \"Local AI Gateway URL\" and assign a self-hosted " \
                "model to the \"Code Embeddings\" feature settings in your GitLab Duo settings")
          end

          context 'and DEVELOPMENT_AI_GATEWAY_URL is set' do
            before do
              stub_env('DEVELOPMENT_AI_GATEWAY_URL', 'http://dev-gateway.com')
            end

            it 'resolves the development URL', :aggregate_failures do
              expect(described_class.request_url!).to eq('http://dev-gateway.com')
              expect(described_class.request_url!(vendored_setting)).to eq('http://dev-gateway.com')
            end
          end
        end
      end
    end

    describe '.access_token_url!' do
      let(:vendored_setting) { build(:ai_feature_setting, :code_completions, provider: :vendored) }

      context 'when the instance is on an online cloud license' do
        before do
          create_current_license(cloud_licensing_enabled: true)
        end

        it 'resolves the token URL of each route', :aggregate_failures do
          expect(described_class.access_token_url!(nil)).to eq("#{url}/v1/code/user_access_token")
          expect(described_class.access_token_url!(vendored_setting))
            .to eq("#{cloud_url}/auth/v1/code/user_access_token")
        end
      end

      context 'when the instance is on an offline cloud license' do
        before do
          create_current_license(cloud_licensing_enabled: true, offline_cloud_licensing_enabled: true)
        end

        it 'resolves the AI Gateway token URL of a self-hosted feature setting' do
          expect(described_class.access_token_url!(build(:ai_feature_setting, :code_completions)))
            .to eq("#{url}/v1/code/user_access_token")
        end

        it 'raises for no feature setting when the token of the unit primitive is not self-signed' do
          expect { described_class.access_token_url!(nil, unit_primitive: :ai_gateway_model_provider_proxy) }
            .to raise_error(no_token_error, 'An offline cloud license is not issued a cloud connector access ' \
              'token, and no self-hosted model setting covers this feature, so the Local AI Gateway would reject ' \
              'the request. This feature is not available with GitLab Duo Self-Hosted.')
        end

        it 'raises naming the title given for a vendored feature setting' do
          expect { described_class.access_token_url!(vendored_setting, title: 'Code completion') }.to raise_error(
            no_token_error,
            "#{reason} Assign a self-hosted model to the \"Code completion\" feature settings in your " \
              "GitLab Duo settings"
          )
        end

        context 'and no AI Gateway URL is set' do
          before do
            stub_application_setting(ai_gateway_url: nil)
          end

          it 'raises naming the URL' do
            expect { described_class.access_token_url!(nil) }
              .to raise_error(no_token_error, "#{reason} Set the \"Local AI Gateway URL\" in your GitLab Duo settings")
          end
        end
      end
    end
  end

  describe '.access_token_url' do
    before do
      stub_application_setting(ai_gateway_url: 'http://local-aigw:5052')
      allow(::CloudConnector::Config).to receive(:base_url).and_return(url)
    end

    let(:cloud_connector_auth_full_url) { "#{url}/auth/v1/code/user_access_token" }
    let(:self_hosted_auth_full_url) { "http://local-aigw:5052/v1/code/user_access_token" }

    context 'when no code_completions_feature_setting is provided' do
      it 'returns the cloud connector auth url' do
        expect(described_class.access_token_url(nil)).to eq(self_hosted_auth_full_url)
      end
    end

    context 'when code_completions_feature_setting is not vendored' do
      it 'returns the self hosted auth url' do
        feature_setting = create(:ai_feature_setting, :code_completions, provider: :self_hosted)

        expect(described_class.access_token_url(feature_setting)).to eq(self_hosted_auth_full_url)
      end
    end

    context 'when code_completions_feature_setting is vendored' do
      it 'returns the cloud connector auth url' do
        feature_setting = create(:ai_feature_setting, :code_completions, provider: :vendored)

        expect(described_class.access_token_url(feature_setting)).to eq(cloud_connector_auth_full_url)
      end
    end
  end

  describe '.cloud_connector_auth_url' do
    context 'when DEVELOPMENT_AI_GATEWAY_URL is set' do
      before do
        stub_env('DEVELOPMENT_AI_GATEWAY_URL', 'http://dev-gateway.com')
      end

      it 'returns the development url' do
        expect(described_class.cloud_connector_auth_url).to eq('http://dev-gateway.com')
      end
    end

    context 'when DEVELOPMENT_AI_GATEWAY_URL is not set' do
      before do
        stub_env('DEVELOPMENT_AI_GATEWAY_URL', nil)
        allow(::CloudConnector::Config).to receive(:base_url).and_return(url)
      end

      it 'returns the cloud connector auth url' do
        expect(described_class.cloud_connector_auth_url).to eq("#{url}/auth")
      end
    end
  end

  describe '.push_feature_flag', :request_store do
    before do
      allow(::Feature).to receive(:enabled?).and_return(true)
    end

    context 'when expanded_ai_logging feature flag on self-managed instance' do
      it 'does not push the feature flag' do
        described_class.push_feature_flag('expanded_ai_logging')

        expect(described_class.enabled_feature_flags).to be_empty
      end
    end

    context 'when expanded_ai_logging feature flag on GitLab.com', :saas do
      it 'pushes the feature flag' do
        described_class.push_feature_flag('expanded_ai_logging')

        expect(described_class.enabled_feature_flags).to contain_exactly('expanded_ai_logging')
      end
    end

    it 'push feature flag' do
      described_class.push_feature_flag("feature_a")
      described_class.push_feature_flag("feature_b")
      described_class.push_feature_flag("feature_c")

      expect(described_class.enabled_feature_flags).to match_array(%w[feature_a feature_b feature_c])
    end
  end

  describe '.expanded_ai_logging_on_self_managed?' do
    subject { described_class.expanded_ai_logging_on_self_managed?(feature_name) }

    context 'when feature name is expanded_ai_logging' do
      let(:feature_name) { :expanded_ai_logging }

      context 'when instance is self-managed' do
        it { is_expected.to be true }
      end

      context 'when instance is GitLab.com', :saas do
        it { is_expected.to be false }
      end
    end

    context 'when feature name is not expanded_ai_logging' do
      let(:feature_name) { :some_other_feature }

      context 'when instance is self-managed' do
        it { is_expected.to be false }
      end

      context 'when instance is GitLab.com', :saas do
        it { is_expected.to be false }
      end
    end
  end

  describe '.enabled_feature_flags', :request_store do
    it 'returns empty' do
      expect(described_class.enabled_feature_flags).to eq([])
    end
  end

  describe '.headers', :request_store do
    let(:user) { build(:user, id: 1) }
    let(:token) { 'instance token' }
    let(:ai_feature) { :test_feature }
    let(:unit_primitive_name) { :test_feature_up }
    let(:agent) { nil }
    let(:lsp_version) { nil }
    let(:standard_context) { instance_double(::Gitlab::Tracking::StandardContext) }
    let(:enabled_instance_verbose_ai_logs) { false }
    let(:is_team_member) { false }
    let(:feature_setting) { nil }
    let(:cloud_connector_headers) do
      {
        'x-gitlab-host-name' => 'hostname',
        'x-gitlab-instance-id' => 'ABCDEF',
        'x-gitlab-global-user-id' => '123ABC',
        'x-gitlab-user-id' => '123',
        'x-gitlab-realm' => 'self-managed',
        'x-gitlab-deployment-type' => 'self-managed',
        'x-gitlab-bersion' => '17.1.0',
        'x-gitlab-feature-enabled-by-namespace-ids' => namespace_ids.join(','),
        'x-gitlab-subject-type' => 'human'
      }
    end

    let(:expected_headers) do
      {
        'X-Gitlab-Authentication-Type' => 'oidc',
        'Authorization' => "Bearer #{token}",
        'x-gitlab-feature-enablement-type' => enablement_type,
        'x-gitlab-unit-primitive' => unit_primitive_name.to_s,
        'x-gitlab-feature-enabled-by-namespace-ids' => namespace_ids.join(','),
        'Content-Type' => 'application/json',
        'X-Gitlab-Is-Team-Member' => is_team_member.to_s,
        'X-Request-ID' => an_instance_of(String),
        'X-Gitlab-Rails-Send-Start' => an_instance_of(String),
        'x-gitlab-enabled-feature-flags' => an_instance_of(String),
        'X-Gitlab-Client-Type' => 'ide',
        'X-Gitlab-Client-Version' => '1.0',
        'X-Gitlab-Client-Name' => 'gitlab-extension',
        'X-Gitlab-Interface' => 'vscode',
        'x-gitlab-enabled-instance-verbose-ai-logs' => 'false',
        'x-gitlab-subject-type' => 'human'
      }.merge(cloud_connector_headers)
    end

    subject(:headers) do
      described_class.headers(
        user: user, unit_primitive_name: unit_primitive_name, ai_feature_name: ai_feature,
        agent: agent, lsp_version: lsp_version, feature_setting: feature_setting
      )
    end

    before do
      stub_application_setting(enabled_instance_verbose_ai_logs: enabled_instance_verbose_ai_logs)

      allow(::CloudConnector::Tokens).to receive(:get)
        .with(
          unit_primitive: unit_primitive_name,
          resource: user,
          subject: user,
          feature_setting: feature_setting,
          extra_claims: { gitlab_team_member: is_team_member, skip_usage_cutoff: is_team_member,
                          feature_enablement_type: enablement_type })
        .and_return(token)
      allow(user).to receive(:allowed_to_use)
        .with(ai_feature, unit_primitive_name: unit_primitive_name, feature_setting: nil, root_namespace: nil)
        .and_return(auth_response)
      allow(Namespace).to receive(:root_ids_for).with(namespace_ids).and_return(namespace_ids)
      allow(::CloudConnector).to(
        receive(:ai_headers).with(user, namespace_ids: namespace_ids, subject: user).and_return(cloud_connector_headers)
      )
      allow(::Gitlab::Tracking::StandardContext).to receive(:new).and_return(standard_context)
      allow(standard_context).to receive(:gitlab_team_member?).with(user&.id).and_return(is_team_member)

      described_class.current_context[:x_gitlab_client_type] = 'ide'
      described_class.current_context[:x_gitlab_client_version] = '1.0'
      described_class.current_context[:x_gitlab_client_name] = 'gitlab-extension'
      described_class.current_context[:x_gitlab_interface] = 'vscode'
    end

    it { is_expected.to match(expected_headers) }

    context 'when extra_claims is passed' do
      subject(:headers) do
        described_class.headers(
          user: user, unit_primitive_name: unit_primitive_name, ai_feature_name: ai_feature,
          agent: agent, lsp_version: lsp_version, feature_setting: feature_setting,
          extra_claims: { tool_access_policies: '{"allow":[],"deny":[]}' }
        )
      end

      before do
        allow(::CloudConnector::Tokens).to receive(:get)
          .with(
            unit_primitive: unit_primitive_name,
            resource: user,
            subject: user,
            feature_setting: feature_setting,
            extra_claims: {
              gitlab_team_member: is_team_member,
              skip_usage_cutoff: is_team_member,
              feature_enablement_type: enablement_type,
              tool_access_policies: '{"allow":[],"deny":[]}'
            })
          .and_return(token)
      end

      it { is_expected.to match(expected_headers) }
    end

    context 'when bearer_token is passed' do
      subject(:headers) do
        described_class.headers(
          user: user, unit_primitive_name: unit_primitive_name, ai_feature_name: ai_feature,
          agent: agent, lsp_version: lsp_version, feature_setting: feature_setting, bearer_token: 'supplied token'
        )
      end

      it 'uses the supplied token without issuing a new one' do
        expect(::CloudConnector::Tokens).not_to receive(:get)

        expect(headers).to match(expected_headers.merge('Authorization' => 'Bearer supplied token'))
      end
    end

    context 'when subject is passed' do
      let(:service_account) { build(:user, :service_account, id: 2) }

      subject(:headers) do
        described_class.headers(
          user: user, unit_primitive_name: unit_primitive_name, ai_feature_name: ai_feature,
          agent: agent, lsp_version: lsp_version, feature_setting: feature_setting, subject: service_account
        )
      end

      it 'issues the token and headers for the subject' do
        expect(::CloudConnector::Tokens).to receive(:get)
          .with(hash_including(resource: user, subject: service_account))
          .and_return(token)
        expect(::CloudConnector).to receive(:ai_headers)
          .with(user, namespace_ids: namespace_ids, subject: service_account)
          .and_return(cloud_connector_headers)

        expect(headers).to match(expected_headers)
      end
    end

    context 'when unit_primitive_name supplied as a String, not Symbol' do
      subject(:headers) do
        described_class.headers(
          user: user, unit_primitive_name: unit_primitive_name.to_s, ai_feature_name: ai_feature,
          agent: agent, lsp_version: lsp_version, feature_setting: feature_setting
        )
      end

      it { is_expected.to match(expected_headers) }
    end

    context 'when agent is set' do
      let(:agent) { 'user agent' }

      it { is_expected.to match(expected_headers.merge('User-Agent' => agent)) }
    end

    context 'when lsp_version is set' do
      let(:lsp_version) { '4.21.0' }

      it { is_expected.to match(expected_headers.merge('X-Gitlab-Language-Server-Version' => lsp_version)) }
    end

    context 'when x_gitlab_tracking_context is set in the current context' do
      let(:tracking_context) { '{"distribution":"npm","execution_environment":"CI"}' }

      before do
        described_class.current_context[:x_gitlab_tracking_context] = tracking_context
      end

      it 'forwards the tracking context header' do
        expect(headers).to include('X-Gitlab-Tracking-Context' => tracking_context)
      end
    end

    context 'when Langsmith is enabled' do
      before do
        allow(Langsmith::RunHelpers).to receive_messages(
          enabled?: true,
          to_headers: {
            "langsmith-trace" => '20240808T090953171943Z18dfa1db-1dfc-4a48-aaf8-a139960955ce'
          }
        )
      end

      it 'includes langsmith header' do
        expect(headers).to include(
          'langsmith-trace' => '20240808T090953171943Z18dfa1db-1dfc-4a48-aaf8-a139960955ce'
        )
      end
    end

    context 'when verbose logs are enabled for instance' do
      let(:enabled_instance_verbose_ai_logs) { true }

      it 'updates the header' do
        expect(headers).to include('x-gitlab-enabled-instance-verbose-ai-logs' => "true")
      end
    end

    context 'when feature flag is pushed' do
      before do
        allow(described_class).to receive(:enabled_feature_flags).and_return(%w[feature_a feature_b])
      end

      it 'includes feature flag header' do
        expect(headers).to include(
          'x-gitlab-enabled-feature-flags' => 'feature_a,feature_b'
        )
      end
    end

    context 'when there is no user' do
      let(:user) { nil }
      let(:namespace_ids) { [] }
      let(:enablement_type) { '' }

      it 'excludes the namespace headers and has an empty x-gitlab-feature-enabled-by-namespace-ids' do
        is_expected.to match(
          expected_headers.except('x-gitlab-namespace-id', 'x-gitlab-root-namespace-id')
          .merge('x-gitlab-feature-enabled-by-namespace-ids' => '')
        )
      end

      it 'sets the correct extra claims' do
        expect(::CloudConnector::Tokens).to receive(:get)
          .with(
            unit_primitive: unit_primitive_name,
            resource: user,
            subject: user,
            extra_claims: { gitlab_team_member: false, skip_usage_cutoff: false,
                            feature_enablement_type: enablement_type },
            feature_setting: nil
          )

        headers
      end
    end

    context 'when a feature setting is passed' do
      let(:feature_setting) { create(:ai_feature_setting, :code_completions, provider: :self_hosted) }

      it 'adds the given feature setting to the token request' do
        expect(::CloudConnector::Tokens).to receive(:get)
          .with(
            unit_primitive: unit_primitive_name,
            resource: user,
            subject: user,
            extra_claims: { gitlab_team_member: false, skip_usage_cutoff: false,
                            feature_enablement_type: enablement_type },
            feature_setting: feature_setting
          )

        headers
      end

      it { is_expected.to match(expected_headers) }
    end

    context 'when user is a GitLab team member' do
      let(:is_team_member) { true }

      it { is_expected.to match(expected_headers) }

      it 'adds extra claims to the cloud connector token' do
        expect(::CloudConnector::Tokens).to receive(:get)
          .with(unit_primitive: unit_primitive_name,
            resource: user,
            subject: user,
            extra_claims: { gitlab_team_member: true, skip_usage_cutoff: true,
                            feature_enablement_type: enablement_type },
            feature_setting: nil
          )

        headers
      end
    end

    context 'when on SaaS', :saas do
      context 'when governing_namespace_id is set' do
        subject(:headers) do
          described_class.headers(
            user: user, unit_primitive_name: unit_primitive_name, ai_feature_name: ai_feature,
            governing_namespace_id: 42, agent: agent, lsp_version: lsp_version, feature_setting: feature_setting
          )
        end

        it 'passes governing_namespace_id as root_namespace_id in extra claims' do
          expect(::CloudConnector::Tokens).to receive(:get)
            .with(
              unit_primitive: unit_primitive_name,
              resource: user,
              subject: user,
              feature_setting: nil,
              extra_claims: { gitlab_team_member: false, skip_usage_cutoff: false,
                              feature_enablement_type: enablement_type, gitlab_root_namespace_id: 42 }
            )
            .and_return(token)

          headers
        end
      end
    end

    describe 'the signed feature_enablement_type claim' do
      let(:enablement_type) { 'duo_pro' }

      it 'carries exactly what the public header carries' do
        captured_claims = nil
        allow(::CloudConnector::Tokens).to receive(:get) do |**args|
          captured_claims = args[:extra_claims]
          token
        end

        result = headers

        expect(result['x-gitlab-feature-enablement-type']).to eq('duo_pro')
        expect(captured_claims[:feature_enablement_type])
          .to eq(result['x-gitlab-feature-enablement-type'])
      end

      it 'resolves the authorization response once for both the claim and the header' do
        allow(::CloudConnector::Tokens).to receive(:get).and_return(token)

        expect(user).to receive(:allowed_to_use).once
          .with(ai_feature, unit_primitive_name: unit_primitive_name, feature_setting: nil, root_namespace: nil)
          .and_return(auth_response)

        headers
      end

      context 'when the user has no enablement type' do
        let(:enablement_type) { '' }

        it 'signs the empty value rather than omitting the claim' do
          captured_claims = nil
          allow(::CloudConnector::Tokens).to receive(:get) do |**args|
            captured_claims = args[:extra_claims]
            token
          end

          headers

          expect(captured_claims).to include(feature_enablement_type: '')
        end
      end
    end
  end

  describe 'internal AI usage', :request_store do
    using RSpec::Parameterized::TableSyntax

    let(:pilot_group) { build_stubbed(:group) }
    let(:other_group) { build_stubbed(:group) }
    let(:pilot_group_id) { pilot_group.id }
    let(:other_group_id) { other_group.id }
    let(:user) { build_stubbed(:user) }
    let(:extra_claims) { {} }

    subject(:headers) do
      described_class.headers(
        user: user, unit_primitive_name: :duo_agent_platform,
        governing_namespace_id: root_namespace_id, extra_claims: extra_claims
      )
    end

    where(:team_member, :saas, :root_namespace_id, :skip_usage_cutoff, :flag_pushed) do
      true  | true  | ref(:pilot_group_id) | false | true
      true  | true  | ref(:other_group_id) | true  | false
      true  | true  | nil                  | true  | false
      false | true  | ref(:pilot_group_id) | false | true
      false | true  | ref(:other_group_id) | false | false
      true  | false | ref(:pilot_group_id) | true  | false
    end

    with_them do
      before do
        stub_saas_features(gitlab_com_subscriptions: saas)
        stub_feature_flags(internal_ai_usage: pilot_group)
        allow(user).to receive(:allowed_to_use).and_return(nil)
        allow(::CloudConnector).to receive(:ai_headers).and_return({})
        allow(::CloudConnector::Tokens).to receive(:get).and_return('token')
        allow_next_instance_of(::Gitlab::Tracking::StandardContext) do |context|
          allow(context).to receive(:gitlab_team_member?).with(user.id).and_return(team_member)
        end
      end

      it 'sets the billing claims from team membership and pilot group enablement' do
        expected_claims = {
          gitlab_team_member: team_member,
          skip_usage_cutoff: skip_usage_cutoff,
          feature_enablement_type: ''
        }
        expected_claims[:gitlab_root_namespace_id] = root_namespace_id if saas && root_namespace_id

        expect(::CloudConnector::Tokens).to receive(:get).with(
          unit_primitive: :duo_agent_platform,
          resource: user,
          subject: user,
          feature_setting: nil,
          extra_claims: expected_claims
        ).and_return('token')

        headers
      end

      it 'propagates pilot membership in the public headers' do
        flags = headers.fetch('x-gitlab-enabled-feature-flags').split(',')

        expect(flags.include?('internal_ai_usage')).to eq(flag_pushed)
      end
    end

    context 'when the pilot flag is disabled', :saas_gitlab_com_subscriptions do
      let(:root_namespace_id) { pilot_group.id }

      before do
        stub_feature_flags(internal_ai_usage: false)
        allow(user).to receive(:allowed_to_use).and_return(nil)
        allow(::CloudConnector).to receive(:ai_headers).and_return({})
        allow_next_instance_of(::Gitlab::Tracking::StandardContext) do |context|
          allow(context).to receive(:gitlab_team_member?).with(user.id).and_return(true)
        end
      end

      it 'keeps the team member bypass and omits the flag', :aggregate_failures do
        extra_claims = {
          gitlab_team_member: true,
          skip_usage_cutoff: true,
          gitlab_root_namespace_id: pilot_group.id,
          feature_enablement_type: ''
        }

        expect(::CloudConnector::Tokens).to receive(:get).with(
          unit_primitive: :duo_agent_platform, resource: user, subject: user, feature_setting: nil,
          extra_claims: extra_claims
        ).and_return('token')

        expect(headers.fetch('x-gitlab-enabled-feature-flags').split(',')).not_to include('internal_ai_usage')
      end
    end

    context 'when the flag is enabled for everyone', :saas_gitlab_com_subscriptions do
      let(:root_namespace_id) { nil }

      before do
        stub_feature_flags(internal_ai_usage: true)
        allow(user).to receive(:allowed_to_use).and_return(nil)
        allow(::CloudConnector).to receive(:ai_headers).and_return({})
        allow_next_instance_of(::Gitlab::Tracking::StandardContext) do |context|
          allow(context).to receive(:gitlab_team_member?).with(user.id).and_return(true)
        end
      end

      it 'keeps the team member bypass when there is no namespace', :aggregate_failures do
        expect(::CloudConnector::Tokens).to receive(:get).with(
          hash_including(extra_claims: hash_including(skip_usage_cutoff: true))
        ).and_return('token')

        expect(headers.fetch('x-gitlab-enabled-feature-flags').split(',')).not_to include('internal_ai_usage')
      end
    end
  end

  describe '.cloud_connector_token' do
    let(:user) { build_stubbed(:user) }

    it 'does not grant a team member bypass to an anonymous user' do
      expect(::CloudConnector::Tokens).to receive(:get).with(
        unit_primitive: :duo_agent_platform, resource: nil, subject: nil, feature_setting: nil,
        extra_claims: { gitlab_team_member: false, skip_usage_cutoff: false, feature_enablement_type: nil }
      ).and_return('token')

      described_class.cloud_connector_token(:duo_agent_platform, nil, enablement_type: nil)
    end

    it 'protects server-owned claims while preserving other caller claims', :saas_gitlab_com_subscriptions do
      group = build_stubbed(:group)
      stub_feature_flags(internal_ai_usage: group)
      allow_next_instance_of(::Gitlab::Tracking::StandardContext) do |context|
        allow(context).to receive(:gitlab_team_member?).with(user.id).and_return(true)
      end

      expect(::CloudConnector::Tokens).to receive(:get).with(
        unit_primitive: :duo_agent_platform, resource: user, subject: user, feature_setting: nil,
        extra_claims: {
          gitlab_team_member: true,
          skip_usage_cutoff: false,
          gitlab_root_namespace_id: group.id,
          feature_enablement_type: nil,
          workflow_id: '123',
          tool_access_policies: '{"allow":[],"deny":[]}'
        }
      ).and_return('token')

      extra_claims = {
        gitlab_team_member: false,
        skip_usage_cutoff: true,
        gitlab_root_namespace_id: 'other',
        workflow_id: '123',
        feature_enablement_type: nil,
        tool_access_policies: '{"allow":[],"deny":[]}'
      }
      described_class.cloud_connector_token(:duo_agent_platform, user,
        root_namespace_id: group.id,
        enablement_type: nil,
        extra_claims: extra_claims)
    end
  end

  describe '.public_headers' do
    let(:user) { build(:user, id: 1) }
    let(:ai_feature) { :test_feature }
    let(:unit_primitive_name) { :test_feature_up }
    let(:namespace_id) { nil }
    let(:governing_namespace_id) { nil }
    let(:project_id) { nil }
    let(:organization_id) { nil }
    let(:enabled_feature_flags) { %w[feature_a feature_b] }
    let(:ai_headers) { { 'x-gitlab-feature-enabled-by-namespace-ids' => '', 'x-gitlab-subject-type' => 'human' } }
    let(:standard_context) { instance_double(::Gitlab::Tracking::StandardContext) }
    let(:is_team_member) { false }
    let(:feature_setting) { nil }

    subject(:public_headers) do
      described_class.public_headers(user: user, ai_feature_name: ai_feature, unit_primitive_name: unit_primitive_name,
        namespace_id: namespace_id, governing_namespace_id: governing_namespace_id, feature_setting: feature_setting,
        project_id: project_id, organization_id: organization_id)
    end

    before do
      stub_application_setting(enabled_instance_verbose_ai_logs: false)

      allow(user).to receive(:allowed_to_use)
        .with(ai_feature, unit_primitive_name: unit_primitive_name, feature_setting: nil, root_namespace: nil)
        .and_return(auth_response)

      allow(described_class).to receive(:enabled_feature_flags)
        .and_return(enabled_feature_flags)

      allow(Namespace).to receive(:root_ids_for).with(namespace_ids).and_return(namespace_ids)

      allow(::CloudConnector).to receive(:ai_headers)
        .with(user, namespace_ids: namespace_ids, subject: user)
        .and_return(ai_headers)

      allow(::Gitlab::Tracking::StandardContext).to receive(:new).and_return(standard_context)
      allow(standard_context).to receive(:gitlab_team_member?).with(user&.id).and_return(is_team_member)
    end

    it 'returns headers with enabled feature flags and AI headers' do
      expected_headers = {
        'x-gitlab-feature-enablement-type' => enablement_type,
        'x-gitlab-unit-primitive' => unit_primitive_name.to_s,
        'x-gitlab-feature-enabled-by-namespace-ids' => '',
        'x-gitlab-subject-type' => 'human',
        'x-gitlab-enabled-feature-flags' => 'feature_a,feature_b',
        'x-gitlab-enabled-instance-verbose-ai-logs' => 'false',
        'X-Gitlab-Is-Team-Member' => 'false'
      }

      expect(public_headers).to eq(expected_headers)
    end

    context 'with internal AI usage pilot membership', :saas_gitlab_com_subscriptions do
      let(:pilot_group) { build_stubbed(:group) }
      let(:other_group) { build_stubbed(:group) }

      before do
        stub_feature_flags(internal_ai_usage: pilot_group)
      end

      it 'scopes the pilot flag to each public header call' do
        allow(::CloudConnector::Tokens).to receive(:get).and_return('token')
        described_class.cloud_connector_token(
          :duo_agent_platform,
          user,
          root_namespace_id: pilot_group.id,
          enablement_type: nil
        )

        flags = [pilot_group.id, other_group.id, nil, pilot_group.id].map do |namespace_id|
          described_class.public_headers(
            user: user, governing_namespace_id: namespace_id,
            ai_feature_name: ai_feature, unit_primitive_name: unit_primitive_name
          ).fetch('x-gitlab-enabled-feature-flags')
        end

        expect(flags).to eq([
          'feature_a,feature_b,internal_ai_usage',
          'feature_a,feature_b',
          'feature_a,feature_b',
          'feature_a,feature_b,internal_ai_usage'
        ])
      end
    end

    context 'when there are no enabled feature flags' do
      let(:enabled_feature_flags) { [] }

      it 'returns headers with empty feature flags string' do
        expected_headers = {
          'x-gitlab-feature-enablement-type' => enablement_type,
          'x-gitlab-unit-primitive' => unit_primitive_name.to_s,
          'x-gitlab-feature-enabled-by-namespace-ids' => '',
          'x-gitlab-subject-type' => 'human',
          'x-gitlab-enabled-feature-flags' => '',
          'x-gitlab-enabled-instance-verbose-ai-logs' => 'false',
          'X-Gitlab-Is-Team-Member' => 'false'
        }

        expect(public_headers).to eq(expected_headers)
      end
    end

    context 'when there are duplicate feature flags' do
      let(:enabled_feature_flags) { %w[feature_a feature_a feature_b] }

      it 'returns headers with unique feature flags' do
        expected_headers = {
          'x-gitlab-feature-enablement-type' => enablement_type,
          'x-gitlab-unit-primitive' => unit_primitive_name.to_s,
          'x-gitlab-feature-enabled-by-namespace-ids' => '',
          'x-gitlab-subject-type' => 'human',
          'x-gitlab-enabled-feature-flags' => 'feature_a,feature_b',
          'x-gitlab-enabled-instance-verbose-ai-logs' => 'false',
          'X-Gitlab-Is-Team-Member' => 'false'
        }

        expect(public_headers).to eq(expected_headers)
      end
    end

    context 'when user is a GitLab team member' do
      let(:is_team_member) { true }

      it 'returns headers with team member set to true' do
        expected_headers = {
          'x-gitlab-feature-enablement-type' => enablement_type,
          'x-gitlab-unit-primitive' => unit_primitive_name.to_s,
          'x-gitlab-feature-enabled-by-namespace-ids' => '',
          'x-gitlab-subject-type' => 'human',
          'x-gitlab-enabled-feature-flags' => 'feature_a,feature_b',
          'x-gitlab-enabled-instance-verbose-ai-logs' => 'false',
          'X-Gitlab-Is-Team-Member' => 'true'
        }

        expect(public_headers).to eq(expected_headers)
      end
    end

    context 'with root namespace extraction' do
      let_it_be(:root_group) { create(:group) }
      let_it_be(:subgroup) { create(:group, parent: root_group) }
      let(:namespace_ids) { [subgroup.id] }

      before do
        allow(Namespace).to receive(:root_ids_for).and_call_original
        allow(::CloudConnector).to receive(:ai_headers)
          .with(user, namespace_ids: [root_group.id], subject: user)
          .and_return(ai_headers)
      end

      it 'extracts root namespace IDs and passes them to CloudConnector' do
        public_headers

        expect(::CloudConnector).to have_received(:ai_headers)
          .with(user, namespace_ids: [root_group.id], subject: user)
      end

      context 'with multiple namespaces from same hierarchy' do
        let_it_be(:subgroup_1) { create(:group, parent: root_group) }
        let_it_be(:subgroup_2) { create(:group, parent: root_group) }
        let(:namespace_ids) { [root_group.id, subgroup_1.id, subgroup_2.id] }

        before do
          allow(::CloudConnector).to receive(:ai_headers)
            .with(user, namespace_ids: [root_group.id], subject: user)
            .and_return(ai_headers)
        end

        it 'deduplicates and passes single root namespace ID to CloudConnector' do
          public_headers

          expect(::CloudConnector).to have_received(:ai_headers)
            .with(user, namespace_ids: [root_group.id], subject: user)
        end
      end
    end

    context 'when feature_setting is provided' do
      let_it_be(:model) { create(:ai_self_hosted_model, model: :claude_3, identifier: 'claude-3-7-sonnet-20250219') }
      let_it_be(:feature_setting) { create(:ai_feature_setting, feature: :code_generations, self_hosted_model: model) }

      it 'passes feature_setting to user.allowed_to_use' do
        expect(user).to receive(:allowed_to_use)
          .with(ai_feature, unit_primitive_name: unit_primitive_name, feature_setting: feature_setting,
            root_namespace: nil)
          .and_return(auth_response)

        public_headers
      end
    end

    context 'when root_namespace is provided' do
      let(:root_namespace) { build_stubbed(:group) }

      subject(:public_headers) do
        described_class.public_headers(user: user, ai_feature_name: ai_feature,
          unit_primitive_name: unit_primitive_name, root_namespace: root_namespace)
      end

      it 'passes root_namespace to user.allowed_to_use' do
        expect(user).to receive(:allowed_to_use)
          .with(ai_feature, unit_primitive_name: unit_primitive_name, feature_setting: nil,
            root_namespace: root_namespace)
          .and_return(auth_response)

        public_headers
      end
    end

    context 'when building namespace headers' do
      context 'when governing_namespace_id is provided' do
        let(:namespace_id) { 2 }
        let(:governing_namespace_id) { 3 }

        it 'includes the namespace ids in the headers' do
          expect(public_headers).to include('x-gitlab-namespace-id' => '2', 'x-gitlab-root-namespace-id' => '3')
        end

        context 'when no namespace_id is provided' do
          let(:namespace_id) { nil }

          it "uses the governing_namespace_id as the namespace_id" do
            expect(public_headers).to include('x-gitlab-namespace-id' => '3', 'x-gitlab-root-namespace-id' => '3')
          end
        end
      end

      context 'when governing_namespace_id is not provided' do
        let(:namespace_id) { 4 }

        it 'does not include the namespace headers' do
          expect(public_headers).not_to have_key('x-gitlab-namespace-id')
          expect(public_headers).not_to have_key('x-gitlab-root-namespace-id')
        end
      end
    end

    context 'when project_id is provided' do
      let(:project_id) { 4 }

      it 'includes the project_id in the headers' do
        expect(public_headers).to include('x-gitlab-project-id' => '4')
      end
    end

    context 'with organization id header' do
      let(:organization_id) { 1 }

      it 'includes organization_id in the headers' do
        expect(public_headers).to include('x-gitlab-organization-id' => '1')
      end

      context 'when organization id is absent' do
        let(:organization_id) { nil }

        it 'does not include organization header' do
          expect(public_headers).not_to have_key('x-gitlab-organization-id')
        end
      end
    end
  end

  describe '.resolve_auth_response', :saas do
    let_it_be(:user) { create(:user) }
    let_it_be(:default_namespace) { create(:group, developers: user) }
    let_it_be(:group) { create(:group, developers: user) }
    let_it_be(:allowed_subgroup) { create(:group, parent: group) }
    let_it_be(:default_namespace_subgroup) { create(:group, parent: default_namespace) }

    before_all do
      create(:ai_namespace_feature_access_rules, :duo_agent_platform,
        root_namespace: group, through_namespace: allowed_subgroup)
      create(:ai_namespace_feature_access_rules, :duo_agent_platform,
        root_namespace: default_namespace, through_namespace: default_namespace_subgroup)
    end

    before do
      allow(user.user_preference).to receive(:duo_default_namespace_with_fallback).and_return(default_namespace)
    end

    subject(:auth_response) do
      described_class.resolve_auth_response(user: user, ai_feature_name: :duo_workflow,
        unit_primitive_name: :duo_agent_platform, root_namespace: root_namespace)
    end

    context 'when the root namespace restricts the feature by group membership' do
      let(:root_namespace) { group }

      it 'applies the access rules of the root namespace, not of the default Duo namespace' do
        expect(auth_response).to have_attributes(
          allowed?: false, enablement_type: 'dap_group_membership', namespace_ids: [group.id]
        )
      end
    end

    context 'without a root namespace' do
      let(:root_namespace) { nil }

      it 'applies the access rules of the default Duo namespace' do
        expect(auth_response).to have_attributes(
          allowed?: false, enablement_type: 'dap_group_membership', namespace_ids: [default_namespace.id]
        )
      end
    end
  end
end
