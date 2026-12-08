# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Observability::O11yProvisioningClient, feature_category: :observability do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:user_namespace) { create(:user_namespace) }

  let(:client) { described_class.new }
  let(:provisioner_url) { 'https://provisioner.example.com/api/v1/provision_requests' }
  let(:api_key) { 'provisioner-api-key' }
  let(:namespace) { group }
  let(:credentials) { nil }

  subject(:provision_namespace) { client.provision_namespace(namespace, user, credentials: credentials) }

  before do
    stub_application_setting(o11y_provisioner_url: provisioner_url, o11y_provisioner_api_key: api_key)
    stub_request(:post, provisioner_url).to_return(status: 201)
  end

  def failure(reason, transient:, http_status: nil)
    {
      success: false,
      error: 'API call failed for observability group setting',
      reason: reason,
      transient: transient,
      http_status: http_status
    }.compact
  end

  describe '#provision_namespace' do
    context 'when the provisioner accepts the request' do
      where(:namespace, :is_user) do
        ref(:group)          | false
        ref(:user_namespace) | true
      end

      with_them do
        it 'sends the request and returns settings params built from it' do
          result = provision_namespace

          expect(WebMock).to have_requested(:post, provisioner_url).with(
            body: hash_including(
              'o11y_provision_request' => hash_including(
                'group_id' => namespace.id,
                'email' => user.email,
                'user_name' => user.name,
                'group_path' => namespace.full_path,
                'is_user' => is_user,
                'password' => result[:settings_params][:o11y_service_password],
                'encryption_key' => result[:settings_params][:o11y_service_post_message_encryption_key]
              )
            ),
            headers: {
              'Content-Type' => 'application/json',
              'User-Agent' => "GitLab/#{Gitlab::VERSION}",
              'X-API-Key' => api_key
            }
          )
          expect(result).to match(
            success: true,
            settings_params: {
              o11y_service_name: namespace.id.to_s,
              o11y_service_user_email: "#{namespace.id}@gitlab-o11y.com",
              o11y_service_password: match(/\A[a-f0-9]{32}\z/),
              o11y_service_post_message_encryption_key: match(/\A[a-f0-9]{64}\z/)
            }
          )
        end
      end
    end

    context 'when credentials are given' do
      let(:credentials) { { password: SecureRandom.hex(16), encryption_key: SecureRandom.hex(32) } }

      it 'sends them and returns success with them' do
        result = provision_namespace

        expect(WebMock).to have_requested(:post, provisioner_url).with(
          body: hash_including(
            'o11y_provision_request' => hash_including(
              'password' => credentials[:password],
              'encryption_key' => credentials[:encryption_key]
            )
          )
        )
        expect(result[:success]).to be(true)
        expect(result[:settings_params]).to include(
          o11y_service_password: credentials.fetch(:password),
          o11y_service_post_message_encryption_key: credentials.fetch(:encryption_key)
        )
      end

      it 'returns failure on 409 Conflict' do
        stub_request(:post, provisioner_url).to_return(status: 409)

        expect(provision_namespace).to eq(failure(:http_error, transient: false, http_status: 409))
      end
    end

    context 'when the provisioner is not configured' do
      where(:url, :key) do
        nil                        | 'provisioner-api-key'
        ''                         | 'provisioner-api-key'
        'https://provisioner.test' | nil
        'https://provisioner.test' | ''
      end

      with_them do
        before do
          stub_application_setting(o11y_provisioner_url: url, o11y_provisioner_api_key: key)
        end

        it 'returns failure without calling the provisioner' do
          expect(provision_namespace).to eq(
            success: false,
            error: 'Observability provisioner is not configured',
            reason: :not_configured,
            transient: false
          )
          expect(WebMock).not_to have_requested(:post, /.*/)
        end
      end
    end

    context 'when the provisioner returns an error status' do
      where(:response_status, :transient) do
        401 | false
        409 | false
        422 | false
        429 | true
        500 | true
        503 | true
      end

      with_them do
        before do
          stub_request(:post, provisioner_url).to_return(status: response_status)
        end

        it 'returns failure with the HTTP status' do
          expect(provision_namespace).to eq(failure(:http_error, transient: transient, http_status: response_status))
        end
      end
    end

    context 'when the request raises' do
      where(:error, :transient, :logged_error) do
        SocketError.new('Network error') | true  | 'Network error'
        Net::ReadTimeout.new             | true  | 'Net::ReadTimeout'
        ref(:blocked_url_error)          | false | 'URL is blocked: https://*****:*****@blocked.example.com/api'
      end

      let(:blocked_url_error) do
        Gitlab::HTTP_V2::BlockedUrlError.new("URL is blocked: https://user:#{'x' * 8}@blocked.example.com/api")
      end

      with_them do
        before do
          allow(Gitlab::HTTP).to receive(:post).and_raise(error)
        end

        it 'logs the sanitized error and returns failure' do
          expect(Gitlab::AppLogger).to receive(:error).with({
            message: 'API request error for observability setting',
            group_id: group.id,
            error: logged_error,
            error_class: error.class.name
          })

          expect(provision_namespace).to eq(failure(:request_error, transient: transient))
        end
      end
    end
  end
end
