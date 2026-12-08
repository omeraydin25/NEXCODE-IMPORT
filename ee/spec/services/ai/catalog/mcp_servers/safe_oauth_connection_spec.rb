# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::McpServers::SafeOauthConnection, feature_category: :workflow_catalog do
  include StubRequests

  let(:token_url) { 'https://auth.example.com/oauth/token' }
  let(:internal_url) { 'http://127.0.0.1:9200/oauth/token' }

  let(:host_class) do
    Class.new do
      include Ai::Catalog::McpServers::SafeOauthConnection

      public :safe_connection_options
    end
  end

  let(:client) do
    OAuth2::Client.new(
      'client-id',
      'client-secret',
      site: 'https://auth.example.com',
      token_url: token_url,
      **host_class.new.safe_connection_options
    )
  end

  subject(:get_token) { client.auth_code.get_token('auth-code') }

  it 'validates every request and connects through the pinning adapter', :aggregate_failures do
    builder = client.connection.builder

    expect(builder.handlers.map(&:klass)).to eq([Faraday::Request::UrlEncoded, Gitlab::Octokit::UrlValidation])
    expect(builder.adapter.klass).to eq(Gitlab::Octokit::NetHttpAdapter)
  end

  it 'sets the request timeouts', :aggregate_failures do
    request_options = client.connection.options

    expect(request_options.open_timeout).to eq(Gitlab::Oauth::DynamicRegistrationClient::REQUEST_TIMEOUT)
    expect(request_options.timeout).to eq(Gitlab::Oauth::DynamicRegistrationClient::REQUEST_TIMEOUT)
  end

  context 'when the token endpoint is public' do
    before do
      stub_dns(token_url, ip_address: '93.184.216.34', port: 443)
      stub_request(:post, token_url).to_return(
        status: 200,
        headers: { 'Content-Type' => 'application/json' },
        body: { access_token: 'access-token' }.to_json
      )
    end

    it 'returns the token' do
      expect(get_token.token).to eq('access-token')
    end
  end

  context 'when the token endpoint is internal' do
    let(:token_url) { internal_url }

    it 'blocks the request' do
      expect { get_token }.to raise_error(Gitlab::HTTP_V2::UrlBlocker::BlockedUrlError)

      expect(a_request(:any, internal_url)).not_to have_been_made
    end
  end

  context 'when the token endpoint redirects to an internal address' do
    before do
      stub_dns(token_url, ip_address: '93.184.216.34', port: 443)
      stub_request(:post, token_url).to_return(status: 307, headers: { 'Location' => internal_url })
    end

    it 'blocks the redirect' do
      expect { get_token }.to raise_error(Gitlab::HTTP_V2::UrlBlocker::BlockedUrlError)

      expect(a_request(:any, internal_url)).not_to have_been_made
    end
  end

  describe 'connecting to the token endpoint' do
    let(:host) { 'auth.rebind.test' }
    let(:pinned_ip) { '93.184.216.34' }
    let(:token_url) { "http://#{host}/oauth/token" }

    around do |example|
      with_net_connect_allowed { example.run }
    end

    before do
      stub_application_setting(dns_rebinding_protection_enabled: true)
      stub_env(Gitlab::HTTP_PROXY_ENV_VARS.index_with(nil))
      stub_dns(token_url, ip_address: pinned_ip)
      allow(TCPSocket).to receive(:open).and_raise(Errno::ECONNREFUSED)
    end

    it 'opens the socket to the validated IP instead of resolving the hostname again' do
      expect { get_token }.to raise_error(Faraday::ConnectionFailed)

      expect(TCPSocket).to have_received(:open).with(pinned_ip, 80, nil, nil)
      expect(TCPSocket).not_to have_received(:open).with(host, any_args)
    end
  end
end
