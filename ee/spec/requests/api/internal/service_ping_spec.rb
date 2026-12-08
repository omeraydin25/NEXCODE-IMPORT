# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Internal::ServicePing, feature_category: :service_ping do
  include_context 'workhorse headers'

  let(:secret) { SecureRandom.random_bytes(Gitlab::JwtAuthenticatable::SECRET_LENGTH) }

  let(:claims) do
    {
      'iss' => ServicePing::InternalApiAuthenticator::JWT_ISSUER,
      'aud' => ServicePing::InternalApiAuthenticator::JWT_AUDIENCE,
      'sub' => 'service-ping-exporter',
      'iat' => Time.current.to_i
    }
  end

  let(:service_ping_header) do
    { ServicePing::InternalApiAuthenticator::API_HEADER => JWT.encode(claims, secret, 'HS256') }
  end

  before do
    allow(ServicePing::InternalApiAuthenticator).to receive(:secret).and_return(secret)
  end

  describe 'GET /internal/service_ping/instance' do
    subject(:optional_metrics_enabled) do
      get api('/internal/service_ping/instance'), headers: service_ping_header.merge(workhorse_headers)

      json_response.dig('settings', 'service_ping_optional_metrics_enabled')
    end

    using RSpec::Parameterized::TableSyntax

    where(:include_optional_metrics, :registration_features_enabled, :expected) do
      true  | false | true
      true  | true  | true
      false | false | false
      false | true  | false
    end

    with_them do
      before do
        stub_application_setting(
          include_optional_metrics_in_service_ping: include_optional_metrics,
          usage_ping_features_enabled: registration_features_enabled
        )
      end

      it 'follows the optional metrics setting used by Service Ping' do
        expect(optional_metrics_enabled).to be(expected)
      end
    end
  end
end
