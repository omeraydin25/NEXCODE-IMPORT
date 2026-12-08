# frozen_string_literal: true

require 'spec_helper'

RSpec.describe EE::Gitlab::Auth::RequestAuthenticator, feature_category: :system_access do
  let(:env) do
    {
      'rack.input' => ''
    }
  end

  let(:request) { ActionDispatch::Request.new(env) }

  subject { Gitlab::Auth::RequestAuthenticator.new(request) }

  describe '#find_sessionless_user' do
    let_it_be(:geo_token_user) { build(:user) }
    let_it_be(:dependency_proxy_user) { build(:user) }

    it 'returns geo_token user first' do
      allow_next_instance_of(::Gitlab::Auth::RequestAuthenticator) do |instance|
        allow(instance).to receive_messages(
          find_user_from_geo_token: geo_token_user,
          find_user_from_dependency_proxy_token: dependency_proxy_user
        )
      end

      expect(subject.find_sessionless_user(:graphql_api)).to eq geo_token_user
    end

    it 'returns nil if no user found' do
      expect(subject.find_sessionless_user(:graphql_api)).to be_nil
    end

    it 'rescue Gitlab::Auth::AuthenticationError exceptions' do
      allow_next_instance_of(::Gitlab::Auth::RequestAuthenticator) do |instance|
        allow(instance).to receive(:find_user_from_geo_token).and_raise(Gitlab::Auth::UnauthorizedError)
      end

      expect(subject.find_sessionless_user(:graphql_api)).to be_nil
    end
  end

  describe 'job token authentication on an API path' do
    let_it_be(:user) { create(:user) }
    let_it_be(:job) { create(:ci_build, :running, user: user) }

    before do
      env['SCRIPT_NAME'] = '/api/v4/job'
      allow(::Gitlab::Audit::Auditor).to receive(:audit)
    end

    it 'resolves a JOB-TOKEN header without streaming the job token audit event' do
      env['HTTP_JOB_TOKEN'] = job.token

      expect(subject.find_sessionless_user(:api)).to eq(user)
      expect(::Gitlab::Audit::Auditor).not_to have_received(:audit)
    end

    it 'resolves basic auth without streaming the job token audit event' do
      env['HTTP_AUTHORIZATION'] =
        ActionController::HttpAuthentication::Basic.encode_credentials(Gitlab::Auth::CI_JOB_USER, job.token)

      expect(subject.find_sessionless_user(:api)).to eq(user)
      expect(::Gitlab::Audit::Auditor).not_to have_received(:audit)
    end
  end

  # Rack::Attack identifies the requester with this class, so an ID-token
  # exchange must count against the user, like a job-token exchange does.
  describe 'CI/CD ID token authentication' do
    let_it_be(:user) { create(:user) }
    let_it_be(:ci_build) { create(:ci_build, :running, user: user) }
    let_it_be(:ci_jwt_signing_key) { OpenSSL::PKey::RSA.generate(2048) }

    let(:id_token) do
      Gitlab::Ci::JwtV2.for_build(ci_build, aud: "#{Gitlab.config.gitlab.url}/api/v4/token_exchange")
    end

    let(:env) do
      {
        'rack.input' => StringIO.new(''),
        'REQUEST_METHOD' => 'POST',
        'PATH_INFO' => path,
        'HTTP_AUTHORIZATION' => "Bearer #{id_token}"
      }
    end

    before do
      stub_application_setting(ci_jwt_signing_key: ci_jwt_signing_key.to_s)
    end

    context 'as the rate limiters, before routing' do
      subject { Gitlab::Auth::RequestAuthenticator.new(request, before_routing: true) }

      context 'on the token exchange endpoint' do
        let(:path) { '/api/v4/token_exchange' }

        it 'identifies the job user' do
          expect(subject.find_sessionless_user(:api)).to eq(user)
        end
      end

      # As for job tokens: the API rejects the ID token there, but the limiter still
      # counts the request against the user.
      context 'on another API endpoint' do
        let(:path) { '/api/v4/user' }

        it 'identifies the job user' do
          expect(subject.find_sessionless_user(:api)).to eq(user)
        end
      end

      context 'on a path outside the API' do
        let(:path) { '/group/project' }

        it { expect(subject.find_sessionless_user(:api)).to be_nil }
      end
    end

    # GraphqlController and the other Rails controllers under /api/ have no Grape endpoint.
    context 'in a Rails controller under the API path' do
      let(:path) { '/api/graphql' }

      it 'does not read the ID token' do
        expect(subject.find_sessionless_user(:api)).to be_nil
      end

      context 'with a personal access token header as well' do
        let_it_be(:pat_user) { create(:user) }
        let_it_be(:pat) { create(:personal_access_token, user: pat_user, scopes: [:api]) }

        before do
          env['HTTP_PRIVATE_TOKEN'] = pat.token
        end

        it 'reads the personal access token' do
          expect(subject.find_sessionless_user(:graphql_api)).to eq(pat_user)
        end
      end
    end

    # ScopeValidator and the admin-mode check build a fresh authenticator inside the
    # endpoint, which has to read the credential the endpoint itself read.
    context 'in an API endpoint, with a personal access token header as well' do
      let_it_be(:pat_user) { create(:user) }
      let_it_be(:pat) { create(:personal_access_token, user: pat_user, scopes: [:api]) }

      let(:path) { '/api/v4/projects/1/issues' }
      let(:endpoint) { instance_double(Grape::Endpoint, route_setting: route_setting) }
      let(:fresh_authenticator) { Gitlab::Auth::RequestAuthenticator.new(request) }

      before do
        env['HTTP_PRIVATE_TOKEN'] = pat.token
        env[Grape::Env::API_ENDPOINT] = endpoint
      end

      context 'when the endpoint does not accept ID tokens' do
        let(:route_setting) { { job_token_allowed: true } }

        it 'reads the personal access token', :aggregate_failures do
          expect(subject.find_sessionless_user(:api)).to eq(pat_user)
          expect(fresh_authenticator.valid_access_token?(scopes: [:api])).to be(true)
          expect(fresh_authenticator.current_token_scopes).to eq([:api])
        end
      end

      context 'when the endpoint has no authentication setting' do
        let(:route_setting) { nil }

        it 'reads the personal access token' do
          expect(subject.find_sessionless_user(:api)).to eq(pat_user)
        end
      end

      context 'when the endpoint accepts ID tokens' do
        let(:path) { '/api/v4/token_exchange' }
        let(:route_setting) { { ci_id_token_allowed: true } }

        it 'reads the ID token, and refuses it as an access token', :aggregate_failures do
          expect(subject.find_sessionless_user(:api)).to eq(user)
          expect(fresh_authenticator.valid_access_token?(scopes: [:api])).to be(false)
        end
      end
    end
  end

  describe '#graphql_authorization_scopes' do
    it 'includes :ai_features and :ai_workflows' do
      scopes = subject.send(:graphql_authorization_scopes)
      expect(scopes).to include(:ai_features, :ai_workflows)
    end

    it 'includes base scopes' do
      scopes = subject.send(:graphql_authorization_scopes)
      expect(scopes).to include(:api, :read_api)
    end
  end
end
