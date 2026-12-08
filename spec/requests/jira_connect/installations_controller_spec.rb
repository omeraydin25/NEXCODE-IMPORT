# frozen_string_literal: true

require 'spec_helper'

RSpec.describe JiraConnect::InstallationsController, :with_current_organization, feature_category: :integrations do
  let_it_be(:installation) { create(:jira_connect_installation, organization: current_organization) }

  describe 'GET /-/jira_connect/installations' do
    before do
      get '/-/jira_connect/installations', params: { jwt: jwt }
    end

    context 'without JWT' do
      let(:jwt) { nil }

      it 'returns 403' do
        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'with valid JWT' do
      let(:qsh) { Atlassian::Jwt.create_query_string_hash('https://gitlab.test/installations', 'GET', 'https://gitlab.test') }
      let(:jwt) { Atlassian::Jwt.encode({ iss: installation.client_key, qsh: qsh }, installation.shared_secret) }

      it 'returns status ok' do
        expect(response).to have_gitlab_http_status(:ok)
      end

      it 'returns the installation as json' do
        expect(json_response).to eq({
          'gitlab_com' => true,
          'instance_url' => nil
        })
      end

      context 'with instance_url' do
        let_it_be(:installation) do
          create(:jira_connect_installation, instance_url: 'https://example.com', organization: current_organization)
        end

        it 'returns the installation as json' do
          expect(json_response).to eq({
            'gitlab_com' => false,
            'instance_url' => 'https://example.com'
          })
        end
      end
    end
  end

  describe 'PUT /-/jira_connect/installations' do
    subject(:do_request) do
      put '/-/jira_connect/installations', params: { jwt: jwt, installation: { instance_url: update_instance_url } }
    end

    let(:update_instance_url) { nil }

    context 'without JWT' do
      let(:jwt) { nil }

      it 'returns 403' do
        do_request

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'with valid JWT' do
      let(:qsh) { Atlassian::Jwt.create_query_string_hash('https://gitlab.test/subscriptions', 'GET', 'https://gitlab.test') }
      let(:jwt) do
        Atlassian::Jwt.encode(
          { iss: installation.client_key, qsh: qsh, sub: 'jira_user_id' },
          installation.shared_secret
        )
      end

      before do
        allow_next_instance_of(Atlassian::JiraConnect::Client) do |client|
          allow(client).to receive(:user_info).with('jira_user_id').and_return(
            Atlassian::JiraConnect::JiraUser.new({ 'groups' => { 'items' => [{ 'name' => 'site-admins' }] } })
          )
        end
      end

      it 'returns 200' do
        do_request

        expect(response).to have_gitlab_http_status(:ok)
      end

      it 'passes jira_user and current organization id to UpdateService' do
        expect(JiraConnectInstallations::UpdateService)
          .to receive(:execute)
          .with(
            installation,
            instance_of(Atlassian::JiraConnect::JiraUser),
            ActionController::Parameters
              .new(instance_url: nil, organization_id: current_organization.id)
              .permit(:instance_url, :organization_id))
          .and_call_original

        do_request
      end

      context 'when jira user is not an admin' do
        before do
          allow_next_instance_of(Atlassian::JiraConnect::Client) do |client|
            allow(client).to receive(:user_info).with('jira_user_id').and_return(
              Atlassian::JiraConnect::JiraUser.new({ 'groups' => { 'items' => [{ 'name' => 'regular-users' }] } })
            )
          end
        end

        it 'returns 403' do
          do_request

          expect(response).to have_gitlab_http_status(:forbidden)
        end
      end

      context 'when JWT has no sub claim' do
        let(:jwt) do
          Atlassian::Jwt.encode({ iss: installation.client_key, qsh: qsh }, installation.shared_secret)
        end

        it 'returns 403' do
          do_request

          expect(response).to have_gitlab_http_status(:forbidden)
        end
      end

      context 'with instance_url param' do
        let(:update_instance_url) { 'https://example.com' }

        context 'instance response with success' do
          before do
            stub_request(:post, 'https://example.com/-/jira_connect/events/installed')
          end

          it 'updates the instance_url' do
            do_request

            expect(json_response).to eq({
              'gitlab_com' => false,
              'instance_url' => 'https://example.com'
            })
          end

          it 'sends an installed event to the self-managed instance' do
            do_request

            expect(WebMock).to have_requested(:post, 'https://example.com/-/jira_connect/events/installed')
          end
        end

        context 'instance response with error' do
          before do
            stub_request(:post, 'https://example.com/-/jira_connect/events/installed').to_return(status: 422)
          end

          it 'returns 422 and errors', :aggregate_failures do
            do_request

            expect(response).to have_gitlab_http_status(:unprocessable_entity)
            expect(json_response).to eq(
              { 'errors' => 'Could not be installed on the instance. Error response code 422' }
            )
          end
        end

        context 'invalid URL' do
          let(:update_instance_url) { 'invalid url' }

          it 'returns 422 and errors', :aggregate_failures do
            do_request

            expect(response).to have_gitlab_http_status(:unprocessable_entity)
            expect(json_response).to eq({
              'errors' => {
                'instance_url' => [
                  'is blocked: Only allowed schemes are http, https',
                  'must be a valid URL'
                ]
              }
            })
          end
        end
      end
    end
  end

  describe 'authentication with a Forge Invocation Token' do
    include_context 'with a Forge Invocation Token'

    it 'is not accepted on an action the Forge app does not call' do
      create(:jira_connect_installation,
        forge_installation_xid: forge_installation_xid, cloud_id: forge_cloud_id, organization: current_organization)

      get '/-/jira_connect/installations', headers: forge_headers

      expect(response).to have_gitlab_http_status(:forbidden)
    end
  end

  describe 'POST /-/jira_connect/installations/register' do
    include_context 'with a Forge Invocation Token'

    let_it_be_with_reload(:installation) { create(:jira_connect_installation, organization: current_organization) }

    let(:params) { { clientKey: installation.client_key } }
    let(:headers) { forge_headers }
    let(:tenant_info_url) { 'https://sample.atlassian.net/_edge/tenant_info' }
    let(:tenant_cloud_id) { forge_cloud_id }

    subject(:register) { post '/-/jira_connect/installations/register', params: params, headers: headers }

    before do
      stub_request(:get, tenant_info_url).to_return(
        status: 200, body: { cloudId: tenant_cloud_id }.to_json, headers: { 'Content-Type' => 'application/json' }
      )
    end

    it 'returns 403 without a Forge Invocation Token' do
      post '/-/jira_connect/installations/register', params: params

      expect(response).to have_gitlab_http_status(:forbidden)
    end

    it 'returns 403 when no Forge app id is configured', :aggregate_failures do
      stub_application_setting(jira_forge_app_id: nil)
      stub_config(jira_connect: { forge_app_id: nil })

      register

      expect(response).to have_gitlab_http_status(:forbidden)
      expect(Atlassian::Forge::InvocationToken).not_to have_received(:new)
    end

    it 'returns 403 when the feature flag is disabled', :aggregate_failures do
      stub_feature_flags(jira_connect_accept_forge_invocation_tokens: false)

      register

      expect(response).to have_gitlab_http_status(:forbidden)
      expect(installation.reload.forge_installation_xid).to be_nil
    end

    it 'returns 403 for a token sent with the JWT scheme' do
      post '/-/jira_connect/installations/register',
        params: params, headers: { 'Authorization' => headers['Authorization'].sub('Bearer', 'JWT') }

      expect(response).to have_gitlab_http_status(:forbidden)
    end

    it 'stores the Forge identifiers on the row found by client key', :aggregate_failures do
      register

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response).to eq('success' => true, 'gitlab_com' => true)
      expect(installation.reload).to have_attributes(
        forge_installation_xid: forge_installation_xid,
        cloud_id: forge_cloud_id,
        jira_api_base_url: forge_api_base_url
      )
    end

    it 'does not store the app system token' do
      post '/-/jira_connect/installations/register',
        params: params, headers: headers.merge('X-Forge-Oauth-System' => 'system-token')

      expect(installation.reload.forge_system_token).to be_nil
    end

    it 'finds a registered row without the client key' do
      installation.update!(
        forge_installation_xid: forge_installation_xid, cloud_id: forge_cloud_id,
        jira_api_base_url: forge_api_base_url
      )

      post '/-/jira_connect/installations/register', headers: headers

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'says when the row belongs to a self-managed instance' do
      installation.update!(instance_url: 'https://gitlab.example.com')

      register

      expect(json_response).to include('gitlab_com' => false)
    end

    it 'returns 422 for an unknown client key' do
      post '/-/jira_connect/installations/register', params: { clientKey: 'unknown' }, headers: headers

      expect(response).to have_gitlab_http_status(:unprocessable_entity)
    end

    it 'returns 422 for an unknown Forge installation without a client key' do
      post '/-/jira_connect/installations/register', headers: headers

      expect(response).to have_gitlab_http_status(:unprocessable_entity)
    end

    context 'when the token has no installation id' do
      let(:forge_installation_xid) { nil }

      it 'returns 422 and does not match a row without a Forge installation id', :aggregate_failures do
        post '/-/jira_connect/installations/register', headers: headers

        expect(response).to have_gitlab_http_status(:unprocessable_entity)
        expect(installation.reload.jira_api_base_url).to be_nil
      end
    end

    it 'refuses a row that holds another Forge installation id', :aggregate_failures do
      other_xid = "ari:cloud:ecosystem::installation/#{SecureRandom.uuid}"
      installation.update!(forge_installation_xid: other_xid, cloud_id: forge_cloud_id)

      register

      expect(response).to have_gitlab_http_status(:conflict)
      expect(installation.reload.forge_installation_xid).to eq(other_xid)
    end

    context 'when the row has no cloud_id' do
      it 'checks the site of the row base URL with tenant_info' do
        register

        expect(WebMock).to have_requested(:get, tenant_info_url)
      end

      context 'when tenant_info names another site' do
        let(:tenant_cloud_id) { 'another-cloud' }

        it 'refuses the row', :aggregate_failures do
          register

          expect(response).to have_gitlab_http_status(:conflict)
          expect(installation.reload.forge_installation_xid).to be_nil
        end
      end

      it 'refuses the row when tenant_info does not answer', :aggregate_failures do
        stub_request(:get, tenant_info_url).to_return(status: 404)

        register

        expect(response).to have_gitlab_http_status(:conflict)
        expect(installation.reload.forge_installation_xid).to be_nil
      end

      context 'with a signed site URL in the token' do
        let(:forge_site_url) { 'https://SAMPLE.atlassian.net' }

        it 'matches the row base URL without tenant_info', :aggregate_failures do
          register

          expect(response).to have_gitlab_http_status(:ok)
          expect(WebMock).not_to have_requested(:get, tenant_info_url)
        end

        context 'when the site URL names another site' do
          let(:forge_site_url) { 'https://another.atlassian.net' }

          it 'refuses the row' do
            register

            expect(response).to have_gitlab_http_status(:conflict)
          end
        end
      end
    end

    it 'returns 422 when another row takes the Forge installation id at the same time' do
      allow_next_found_instance_of(JiraConnectInstallation) do |row|
        allow(row).to receive(:update).and_raise(ActiveRecord::RecordNotUnique)
      end

      register

      expect(response).to have_gitlab_http_status(:unprocessable_entity)
    end

    it 'refuses a row that belongs to another Jira site', :aggregate_failures do
      installation.update!(cloud_id: 'another-cloud')

      register

      expect(response).to have_gitlab_http_status(:conflict)
      expect(installation.reload.forge_installation_xid).to be_nil
    end
  end
end
