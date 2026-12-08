# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::SecretDetection::PartnerTokens::Registry, feature_category: :secret_detection do
  describe 'PARTNERS configuration' do
    using RSpec::Parameterized::TableSyntax

    where(:token_type, :client_class, :rate_limit_key, :enabled_targets) do
      'AWS' |
        ::Security::SecretDetection::PartnerTokens::AwsClient |
        :partner_aws_api |
        Security::SecretDetection::Scanners::ALL
      'GCP API key' |
        ::Security::SecretDetection::PartnerTokens::Gcp::ApiKey |
        :partner_gcp_api |
        Security::SecretDetection::Scanners::ALL
      'Postman API token' |
        ::Security::SecretDetection::PartnerTokens::PostmanClient |
        :partner_postman_api |
        Security::SecretDetection::Scanners::ALL
      'Github Personal Access Token' |
        ::Security::SecretDetection::PartnerTokens::Github::PersonalAccessToken |
        :partner_github_api |
        [Security::SecretDetection::Scanners::GSS]
      'GithubFineGrainedPersonalAccessToken' |
        ::Security::SecretDetection::PartnerTokens::Github::FineGrainedPersonalAccessToken |
        :partner_github_api |
        [Security::SecretDetection::Scanners::GSS]
      'Github OAuth Access Token' |
        ::Security::SecretDetection::PartnerTokens::Github::OauthAccessToken |
        :partner_github_api |
        [Security::SecretDetection::Scanners::GSS]
      'GithubAppInstallationToken' |
        ::Security::SecretDetection::PartnerTokens::Github::AppInstallationToken |
        :partner_github_api |
        [Security::SecretDetection::Scanners::GSS]
      'OpenAiProjectKey' |
        ::Security::SecretDetection::PartnerTokens::Openai::ProjectKey |
        :partner_openai_api |
        [Security::SecretDetection::Scanners::GSS]
      'OpenAiServiceAccountKey' |
        ::Security::SecretDetection::PartnerTokens::Openai::ServiceAccountKey |
        :partner_openai_api |
        [Security::SecretDetection::Scanners::GSS]
      'OpenAiServiceAdminKey' |
        ::Security::SecretDetection::PartnerTokens::Openai::AdminKey |
        :partner_openai_api |
        [Security::SecretDetection::Scanners::GSS]
      'open ai token' |
        ::Security::SecretDetection::PartnerTokens::Openai::UserApiKey |
        :partner_openai_api |
        [Security::SecretDetection::Scanners::GSS]
      'anthropic_key' |
        ::Security::SecretDetection::PartnerTokens::AnthropicClient |
        :partner_anthropic_api |
        [Security::SecretDetection::Scanners::GSS]
      'Heroku API Key' |
        ::Security::SecretDetection::PartnerTokens::HerokuClient |
        :partner_heroku_api |
        [Security::SecretDetection::Scanners::GSS]
      'StripeLiveSecretKey' |
        ::Security::SecretDetection::PartnerTokens::Stripe::LiveSecretKey |
        :partner_stripe_api |
        [Security::SecretDetection::Scanners::GSS]
      'StripeLiveRestrictedKey' |
        ::Security::SecretDetection::PartnerTokens::Stripe::LiveRestrictedKey |
        :partner_stripe_api |
        [Security::SecretDetection::Scanners::GSS]
      'StripeLivePublishableKey' |
        ::Security::SecretDetection::PartnerTokens::Stripe::LivePublishableKey |
        :partner_stripe_api |
        [Security::SecretDetection::Scanners::GSS]
      'StripeLiveShortSecretKey' |
        ::Security::SecretDetection::PartnerTokens::Stripe::LiveShortSecretKey |
        :partner_stripe_api |
        [Security::SecretDetection::Scanners::GSS]
      'StripeTestSecretKey' |
        ::Security::SecretDetection::PartnerTokens::Stripe::TestSecretKey |
        :partner_stripe_api |
        [Security::SecretDetection::Scanners::GSS]
      'StripeTestRestrictedKey' |
        ::Security::SecretDetection::PartnerTokens::Stripe::TestRestrictedKey |
        :partner_stripe_api |
        [Security::SecretDetection::Scanners::GSS]
      'StripeTestPublishableKey' |
        ::Security::SecretDetection::PartnerTokens::Stripe::TestPublishableKey |
        :partner_stripe_api |
        [Security::SecretDetection::Scanners::GSS]
      'StripeTestShortSecretKey' |
        ::Security::SecretDetection::PartnerTokens::Stripe::TestShortSecretKey |
        :partner_stripe_api |
        [Security::SecretDetection::Scanners::GSS]
      'DataDogAPIKey' |
        ::Security::SecretDetection::PartnerTokens::DatadogClient |
        :partner_datadog_api |
        [Security::SecretDetection::Scanners::GSS]
      'Sendgrid API token' |
        ::Security::SecretDetection::PartnerTokens::SendgridClient |
        :partner_sendgrid_api |
        [Security::SecretDetection::Scanners::GSS]
      'npm access token' |
        ::Security::SecretDetection::PartnerTokens::NpmClient |
        :partner_npm_api |
        [Security::SecretDetection::Scanners::GSS]
      'Hashicorp Terraform user/org API token' |
        ::Security::SecretDetection::PartnerTokens::HashicorpTerraformClient |
        :partner_hashicorp_api |
        [Security::SecretDetection::Scanners::GSS]
      'EasyPost API token' |
        ::Security::SecretDetection::PartnerTokens::EasypostClient |
        :partner_easypost_api |
        [Security::SecretDetection::Scanners::GSS]
      'EasyPost test API token' |
        ::Security::SecretDetection::PartnerTokens::EasypostTestClient |
        :partner_easypost_api |
        [Security::SecretDetection::Scanners::GSS]
      'GoCardless API token' |
        ::Security::SecretDetection::PartnerTokens::GocardlessClient |
        :partner_gocardless_api |
        [Security::SecretDetection::Scanners::GSS]
      'Pulumi API token' |
        ::Security::SecretDetection::PartnerTokens::PulumiClient |
        :partner_pulumi_api |
        [Security::SecretDetection::Scanners::GSS]
      'AdafruitIOKey' |
        ::Security::SecretDetection::PartnerTokens::AdafruitClient |
        :partner_adafruit_api |
        [Security::SecretDetection::Scanners::GSS]
      'AsanaPersonalAccessTokenV1' |
        ::Security::SecretDetection::PartnerTokens::AsanaV1Client |
        :partner_asana_api |
        [Security::SecretDetection::Scanners::GSS]
      'AsanaPersonalAccessTokenV2' |
        ::Security::SecretDetection::PartnerTokens::AsanaV2Client |
        :partner_asana_api |
        [Security::SecretDetection::Scanners::GSS]
      'Fastly API token' |
        ::Security::SecretDetection::PartnerTokens::FastlyClient |
        :partner_fastly_api |
        [Security::SecretDetection::Scanners::GSS]
      'HuggingFaceUserAccessToken' |
        ::Security::SecretDetection::PartnerTokens::HuggingfaceClient |
        :partner_huggingface_api |
        [Security::SecretDetection::Scanners::GSS]
      'CDSCanadaNotifyAPIKey' |
        ::Security::SecretDetection::PartnerTokens::GcNotifyClient |
        :partner_gcnotify_api |
        [Security::SecretDetection::Scanners::GSS]
      'TailscaleApiAccessToken' |
        ::Security::SecretDetection::PartnerTokens::TailscaleClient |
        :partner_tailscale_api |
        [Security::SecretDetection::Scanners::GSS]
      'Hubspot API token' |
        ::Security::SecretDetection::PartnerTokens::HubspotClient |
        :partner_hubspot_api |
        [Security::SecretDetection::Scanners::GSS]
      'digitalocean-pat' |
        ::Security::SecretDetection::PartnerTokens::DigitaloceanPatClient |
        :partner_digitalocean_api |
        [Security::SecretDetection::Scanners::GSS]
      'digitalocean-access-token' |
        ::Security::SecretDetection::PartnerTokens::DigitaloceanOauthClient |
        :partner_digitalocean_api |
        [Security::SecretDetection::Scanners::GSS]
      'Doppler API token' |
        ::Security::SecretDetection::PartnerTokens::DopplerPersonalClient |
        :partner_doppler_api |
        [Security::SecretDetection::Scanners::GSS]
      'Doppler Service token' |
        ::Security::SecretDetection::PartnerTokens::DopplerServiceClient |
        :partner_doppler_api |
        [Security::SecretDetection::Scanners::GSS]
      'FlutterwaveProdSecretKey' |
        ::Security::SecretDetection::PartnerTokens::FlutterwaveClient |
        :partner_flutterwave_api |
        [Security::SecretDetection::Scanners::GSS]
      'Flutterwave secret key' |
        ::Security::SecretDetection::PartnerTokens::FlutterwaveTestClient |
        :partner_flutterwave_api |
        [Security::SecretDetection::Scanners::GSS]
      'Beamer API token' |
        ::Security::SecretDetection::PartnerTokens::BeamerClient |
        :partner_beamer_api |
        [Security::SecretDetection::Scanners::GSS]
      'Shippo API token' |
        ::Security::SecretDetection::PartnerTokens::ShippoClient |
        :partner_shippo_api |
        [Security::SecretDetection::Scanners::GSS]
      'Shippo Test API token' |
        ::Security::SecretDetection::PartnerTokens::ShippoTestClient |
        :partner_shippo_api |
        [Security::SecretDetection::Scanners::GSS]
      'messagebird-api-token' |
        ::Security::SecretDetection::PartnerTokens::MessagebirdClient |
        :partner_messagebird_api |
        [Security::SecretDetection::Scanners::GSS]
      'HighnoteLiveSecretKey' |
        ::Security::SecretDetection::PartnerTokens::HighnoteLiveClient |
        :partner_highnote_api |
        [Security::SecretDetection::Scanners::GSS]
      'HighnoteTestSecretKey' |
        ::Security::SecretDetection::PartnerTokens::HighnoteTestClient |
        :partner_highnote_api |
        [Security::SecretDetection::Scanners::GSS]
      'Ionic API token' |
        ::Security::SecretDetection::PartnerTokens::IonicClient |
        :partner_ionic_api |
        [Security::SecretDetection::Scanners::GSS]
      'Typeform API token' |
        ::Security::SecretDetection::PartnerTokens::TypeformClient |
        :partner_typeform_api |
        [Security::SecretDetection::Scanners::GSS]
      'Linear API token' |
        ::Security::SecretDetection::PartnerTokens::LinearClient |
        :partner_linear_api |
        [Security::SecretDetection::Scanners::GSS]
      'Mailgun private API token' |
        ::Security::SecretDetection::PartnerTokens::MailgunClient |
        :partner_mailgun_api |
        [Security::SecretDetection::Scanners::GSS]
      'Intercom API token' |
        ::Security::SecretDetection::PartnerTokens::IntercomClient |
        :partner_intercom_api |
        [Security::SecretDetection::Scanners::GSS]
      'GrafanaCloudAccessPolicyToken' |
        ::Security::SecretDetection::PartnerTokens::GrafanaCloudClient |
        :partner_grafana_cloud_api |
        [Security::SecretDetection::Scanners::GSS]
      'Rubygem API token' |
        ::Security::SecretDetection::PartnerTokens::RubygemsClient |
        :partner_rubygems_api |
        [Security::SecretDetection::Scanners::GSS]
      'Sendinblue API token' |
        ::Security::SecretDetection::PartnerTokens::BrevoClient |
        :partner_brevo_api |
        [Security::SecretDetection::Scanners::GSS]
      'Dropbox short lived API token' |
        ::Security::SecretDetection::PartnerTokens::DropboxShortLivedClient |
        :partner_dropbox_api |
        [Security::SecretDetection::Scanners::GSS]
      'DropboxAppAccessToken' |
        ::Security::SecretDetection::PartnerTokens::DropboxAppClient |
        :partner_dropbox_api |
        [Security::SecretDetection::Scanners::GSS]
      'ContentfulPersonalAccessToken' |
        ::Security::SecretDetection::PartnerTokens::ContentfulClient |
        :partner_contentful_api |
        [Security::SecretDetection::Scanners::GSS]
      'PostHogPersonalAPIkey' |
        ::Security::SecretDetection::PartnerTokens::PosthogClient |
        :partner_posthog_api |
        [Security::SecretDetection::Scanners::GSS]
      'LangChainAPIKey' |
        ::Security::SecretDetection::PartnerTokens::LangchainClient |
        :partner_langchain_api |
        [Security::SecretDetection::Scanners::GSS]
      'Segment Public API token' |
        ::Security::SecretDetection::PartnerTokens::SegmentClient |
        :partner_segment_api |
        [Security::SecretDetection::Scanners::GSS]
      'New Relic user API Key' |
        ::Security::SecretDetection::PartnerTokens::NewRelicClient |
        :partner_new_relic_api |
        [Security::SecretDetection::Scanners::GSS]
      'Lob API Key' |
        ::Security::SecretDetection::PartnerTokens::LobClient |
        :partner_lob_api |
        [Security::SecretDetection::Scanners::GSS]
      'Onfido Live API Token' |
        ::Security::SecretDetection::PartnerTokens::OnfidoClient |
        :partner_onfido_api |
        [Security::SecretDetection::Scanners::GSS]
      'SlackAppLevelToken' |
        ::Security::SecretDetection::PartnerTokens::Slack::AppLevelToken |
        :partner_slack_api |
        [Security::SecretDetection::Scanners::GSS]
      'SlackAppConfigurationToken' |
        ::Security::SecretDetection::PartnerTokens::Slack::AppConfigurationToken |
        :partner_slack_api |
        [Security::SecretDetection::Scanners::GSS]
      'AtlassianApiKey' |
        ::Security::SecretDetection::PartnerTokens::AtlassianClient |
        :partner_atlassian_api |
        [Security::SecretDetection::Scanners::GSS]
    end

    with_them do
      it 'has correct configuration' do
        config = described_class::PARTNERS[token_type]

        expect(config).to include(
          client_class: client_class,
          rate_limit_key: rate_limit_key,
          enabled: true,
          enabled_targets: enabled_targets
        )
      end
    end
  end

  describe '.partner_for' do
    shared_examples 'returns partner configuration' do |token_type|
      it 'returns the configuration hash' do
        config = described_class.partner_for(token_type)

        expect(config).to be_a(Hash)
        expect(config).to include(:client_class, :rate_limit_key, :enabled)
      end
    end

    shared_examples 'returns nil for invalid input' do |input|
      it 'returns nil' do
        expect(described_class.partner_for(input)).to be_nil
      end
    end

    context 'with valid token types' do
      ['AWS', 'GCP API key', 'Postman API token'].each do |token_type|
        it_behaves_like 'returns partner configuration', token_type
      end
    end

    context 'with invalid inputs' do
      it_behaves_like 'returns nil for invalid input', 'unknown_token'
      it_behaves_like 'returns nil for invalid input', nil
      it_behaves_like 'returns nil for invalid input', ''
      it_behaves_like 'returns nil for invalid input', 123
    end

    context 'with disabled partner' do
      before do
        stub_const("#{described_class}::PARTNERS", {
          'disabled_token' => {
            client_class: 'SomeClass',
            rate_limit_key: :some_key,
            enabled: false
          }
        })
      end

      it 'returns nil for disabled partners' do
        expect(described_class.partner_for('disabled_token')).to be_nil
      end
    end
  end

  describe '.client_for' do
    shared_examples 'instantiates client successfully' do |token_type, client_class|
      it 'returns new instance of client class' do
        client = described_class.client_for(token_type)
        expect(client).to be_a(client_class)
      end
    end

    shared_examples 'handles missing client class' do |token_type|
      it 'tracks exception and returns nil' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(kind_of(NameError), hash_including(:token_type, :client_class))

        expect(described_class.client_for(token_type)).to be_nil
      end
    end

    context 'with existing client classes' do
      it_behaves_like 'instantiates client successfully',
        'AWS',
        ::Security::SecretDetection::PartnerTokens::AwsClient
    end

    it 'passes the request timeout to the client' do
      expect(::Security::SecretDetection::PartnerTokens::AwsClient).to receive(:new).with(request_timeout: 5)

      described_class.client_for('AWS', request_timeout: 5)
    end

    context 'with non-existent client classes' do
      before do
        stub_const("#{described_class}::PARTNERS", described_class::PARTNERS.merge(
          'fake_token' => {
            client_class: 'NonExistentClass',
            rate_limit_key: :fake_api,
            enabled: true
          }
        ))
      end

      it_behaves_like 'handles missing client class', 'fake_token'
    end

    context 'with unsupported token type' do
      it 'returns nil without tracking error' do
        expect(Gitlab::ErrorTracking).not_to receive(:track_exception)
        expect(described_class.client_for('unknown')).to be_nil
      end
    end
  end

  describe '.rate_limit_key_for' do
    using RSpec::Parameterized::TableSyntax

    where(:token_type, :expected_key) do
      'AWS'                                  | :partner_aws_api
      'GCP API key'                          | :partner_gcp_api
      'Postman API token'                    | :partner_postman_api
      'Github Personal Access Token'         | :partner_github_api
      'GithubFineGrainedPersonalAccessToken' | :partner_github_api
      'Github OAuth Access Token'            | :partner_github_api
      'GithubAppInstallationToken'           | :partner_github_api
      'OpenAiProjectKey'                     | :partner_openai_api
      'OpenAiServiceAccountKey'              | :partner_openai_api
      'OpenAiServiceAdminKey'                | :partner_openai_api
      'open ai token'                        | :partner_openai_api
      'anthropic_key'                        | :partner_anthropic_api
      'Heroku API Key'                       | :partner_heroku_api
      'StripeLiveSecretKey'                  | :partner_stripe_api
      'StripeLiveRestrictedKey'              | :partner_stripe_api
      'StripeLivePublishableKey'             | :partner_stripe_api
      'StripeLiveShortSecretKey'             | :partner_stripe_api
      'StripeTestSecretKey'                  | :partner_stripe_api
      'StripeTestRestrictedKey'              | :partner_stripe_api
      'StripeTestPublishableKey'             | :partner_stripe_api
      'StripeTestShortSecretKey'             | :partner_stripe_api
      'DataDogAPIKey'                        | :partner_datadog_api
      'EasyPost API token'                   | :partner_easypost_api
      'EasyPost test API token'              | :partner_easypost_api
      'GoCardless API token'                 | :partner_gocardless_api
      'Pulumi API token'                     | :partner_pulumi_api
      'Hashicorp Terraform user/org API token' | :partner_hashicorp_api
      'Sendgrid API token'                   | :partner_sendgrid_api
      'npm access token'                     | :partner_npm_api
      'AdafruitIOKey'                        | :partner_adafruit_api
      'AsanaPersonalAccessTokenV1'           | :partner_asana_api
      'AsanaPersonalAccessTokenV2'           | :partner_asana_api
      'Fastly API token'                     | :partner_fastly_api
      'HuggingFaceUserAccessToken'           | :partner_huggingface_api
      'CDSCanadaNotifyAPIKey'                | :partner_gcnotify_api
      'TailscaleApiAccessToken'              | :partner_tailscale_api
      'Hubspot API token'                    | :partner_hubspot_api
      'digitalocean-pat'                     | :partner_digitalocean_api
      'digitalocean-access-token'            | :partner_digitalocean_api
      'Doppler API token'                    | :partner_doppler_api
      'Doppler Service token'                | :partner_doppler_api
      'FlutterwaveProdSecretKey'             | :partner_flutterwave_api
      'Flutterwave secret key'               | :partner_flutterwave_api
      'Beamer API token'                     | :partner_beamer_api
      'Shippo API token'                     | :partner_shippo_api
      'Shippo Test API token'                | :partner_shippo_api
      'messagebird-api-token'                | :partner_messagebird_api
      'HighnoteLiveSecretKey'                | :partner_highnote_api
      'HighnoteTestSecretKey'                | :partner_highnote_api
      'Ionic API token'                      | :partner_ionic_api
      'Typeform API token'                   | :partner_typeform_api
      'Linear API token'                     | :partner_linear_api
      'Mailgun private API token'            | :partner_mailgun_api
      'Intercom API token'                   | :partner_intercom_api
      'GrafanaCloudAccessPolicyToken'        | :partner_grafana_cloud_api
      'Rubygem API token'                    | :partner_rubygems_api
      'Sendinblue API token'                 | :partner_brevo_api
      'Dropbox short lived API token'        | :partner_dropbox_api
      'DropboxAppAccessToken'                | :partner_dropbox_api
      'ContentfulPersonalAccessToken'        | :partner_contentful_api
      'PostHogPersonalAPIkey'                | :partner_posthog_api
      'LangChainAPIKey'                      | :partner_langchain_api
      'Segment Public API token'             | :partner_segment_api
      'New Relic user API Key'               | :partner_new_relic_api
      'Lob API Key'                          | :partner_lob_api
      'Onfido Live API Token'                | :partner_onfido_api
      'SlackAppLevelToken'                   | :partner_slack_api
      'SlackAppConfigurationToken'           | :partner_slack_api
      'AtlassianApiKey'                      | :partner_atlassian_api
      'unknown_token'                        | nil
      nil | nil
    end

    with_them do
      it 'returns the correct rate limit key' do
        expect(described_class.rate_limit_key_for(token_type)).to eq(expected_key)
      end
    end
  end

  describe '.enabled_targets_for' do
    using RSpec::Parameterized::TableSyntax

    where(:token_type, :expected) do
      'AWS'                                  | Security::SecretDetection::Scanners::ALL
      'GCP API key'                          | Security::SecretDetection::Scanners::ALL
      'Postman API token'                    | Security::SecretDetection::Scanners::ALL
      'Github Personal Access Token'         | [Security::SecretDetection::Scanners::GSS]
      'GithubFineGrainedPersonalAccessToken' | [Security::SecretDetection::Scanners::GSS]
      'Github OAuth Access Token'            | [Security::SecretDetection::Scanners::GSS]
      'GithubAppInstallationToken'           | [Security::SecretDetection::Scanners::GSS]
      'OpenAiProjectKey'                     | [Security::SecretDetection::Scanners::GSS]
      'OpenAiServiceAccountKey'              | [Security::SecretDetection::Scanners::GSS]
      'OpenAiServiceAdminKey'                | [Security::SecretDetection::Scanners::GSS]
      'open ai token'                        | [Security::SecretDetection::Scanners::GSS]
      'anthropic_key'                        | [Security::SecretDetection::Scanners::GSS]
      'Heroku API Key'                       | [Security::SecretDetection::Scanners::GSS]
      'StripeLiveSecretKey'                  | [Security::SecretDetection::Scanners::GSS]
      'StripeLiveRestrictedKey'              | [Security::SecretDetection::Scanners::GSS]
      'StripeLivePublishableKey'             | [Security::SecretDetection::Scanners::GSS]
      'StripeLiveShortSecretKey'             | [Security::SecretDetection::Scanners::GSS]
      'StripeTestSecretKey'                  | [Security::SecretDetection::Scanners::GSS]
      'StripeTestRestrictedKey'              | [Security::SecretDetection::Scanners::GSS]
      'StripeTestPublishableKey'             | [Security::SecretDetection::Scanners::GSS]
      'StripeTestShortSecretKey'             | [Security::SecretDetection::Scanners::GSS]
      'DataDogAPIKey'                        | [Security::SecretDetection::Scanners::GSS]
      'EasyPost API token'                   | [Security::SecretDetection::Scanners::GSS]
      'EasyPost test API token'              | [Security::SecretDetection::Scanners::GSS]
      'GoCardless API token'                 | [Security::SecretDetection::Scanners::GSS]
      'Pulumi API token'                     | [Security::SecretDetection::Scanners::GSS]
      'Hashicorp Terraform user/org API token' | [Security::SecretDetection::Scanners::GSS]
      'Sendgrid API token'                   | [Security::SecretDetection::Scanners::GSS]
      'npm access token'                     | [Security::SecretDetection::Scanners::GSS]
      'AdafruitIOKey'                        | [Security::SecretDetection::Scanners::GSS]
      'AsanaPersonalAccessTokenV1'           | [Security::SecretDetection::Scanners::GSS]
      'AsanaPersonalAccessTokenV2'           | [Security::SecretDetection::Scanners::GSS]
      'Fastly API token'                     | [Security::SecretDetection::Scanners::GSS]
      'HuggingFaceUserAccessToken'           | [Security::SecretDetection::Scanners::GSS]
      'CDSCanadaNotifyAPIKey'                | [Security::SecretDetection::Scanners::GSS]
      'TailscaleApiAccessToken'              | [Security::SecretDetection::Scanners::GSS]
      'Hubspot API token'                    | [Security::SecretDetection::Scanners::GSS]
      'digitalocean-pat'                     | [Security::SecretDetection::Scanners::GSS]
      'digitalocean-access-token'            | [Security::SecretDetection::Scanners::GSS]
      'Doppler API token'                    | [Security::SecretDetection::Scanners::GSS]
      'Doppler Service token'                | [Security::SecretDetection::Scanners::GSS]
      'FlutterwaveProdSecretKey'             | [Security::SecretDetection::Scanners::GSS]
      'Flutterwave secret key'               | [Security::SecretDetection::Scanners::GSS]
      'Beamer API token'                     | [Security::SecretDetection::Scanners::GSS]
      'Shippo API token'                     | [Security::SecretDetection::Scanners::GSS]
      'Shippo Test API token'                | [Security::SecretDetection::Scanners::GSS]
      'messagebird-api-token'                | [Security::SecretDetection::Scanners::GSS]
      'HighnoteLiveSecretKey'                | [Security::SecretDetection::Scanners::GSS]
      'HighnoteTestSecretKey'                | [Security::SecretDetection::Scanners::GSS]
      'Ionic API token'                      | [Security::SecretDetection::Scanners::GSS]
      'Typeform API token'                   | [Security::SecretDetection::Scanners::GSS]
      'Linear API token'                     | [Security::SecretDetection::Scanners::GSS]
      'Mailgun private API token'            | [Security::SecretDetection::Scanners::GSS]
      'Intercom API token'                   | [Security::SecretDetection::Scanners::GSS]
      'GrafanaCloudAccessPolicyToken'        | [Security::SecretDetection::Scanners::GSS]
      'Rubygem API token'                    | [Security::SecretDetection::Scanners::GSS]
      'Sendinblue API token'                 | [Security::SecretDetection::Scanners::GSS]
      'Dropbox short lived API token'        | [Security::SecretDetection::Scanners::GSS]
      'DropboxAppAccessToken'                | [Security::SecretDetection::Scanners::GSS]
      'ContentfulPersonalAccessToken'        | [Security::SecretDetection::Scanners::GSS]
      'PostHogPersonalAPIkey'                | [Security::SecretDetection::Scanners::GSS]
      'LangChainAPIKey'                      | [Security::SecretDetection::Scanners::GSS]
      'Segment Public API token'             | [Security::SecretDetection::Scanners::GSS]
      'New Relic user API Key'               | [Security::SecretDetection::Scanners::GSS]
      'Lob API Key'                          | [Security::SecretDetection::Scanners::GSS]
      'Onfido Live API Token'                | [Security::SecretDetection::Scanners::GSS]
      'SlackAppLevelToken'                   | [Security::SecretDetection::Scanners::GSS]
      'SlackAppConfigurationToken'           | [Security::SecretDetection::Scanners::GSS]
      'AtlassianApiKey'                      | [Security::SecretDetection::Scanners::GSS]
      'unknown_token'                        | []
    end

    with_them do
      it 'returns the targets whose findings are verified' do
        expect(described_class.enabled_targets_for(token_type)).to eq(expected)
      end
    end

    it 'returns no targets for a nil token type' do
      expect(described_class.enabled_targets_for(nil)).to eq([])
    end
  end
end
