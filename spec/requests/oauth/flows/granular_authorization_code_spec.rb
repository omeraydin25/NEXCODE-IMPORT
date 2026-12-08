# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'GitLab OAuth2 authorization code flow for granular applications', :aggregate_failures,
  feature_category: :permissions do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:group) { create(:group, organization: organization) }
  let_it_be(:other_group) { create(:group, organization: organization) }
  let_it_be(:user) { create(:user, :with_namespace, organizations: [organization], developer_of: [group, other_group]) }
  let_it_be_with_reload(:application) do
    create(:oauth_application, :granular, scopes: 'api', redirect_uri: 'https://example.com/oauth/callback',
      boundary: Authz::Boundary.for(group), permissions: :read_group)
  end

  let(:authorization_params) do
    { client_id: application.uid, response_type: 'code', redirect_uri: application.redirect_uri, scope: 'api' }
  end

  let(:client_params) { { client_id: application.uid, client_secret: application.secret } }

  before do
    # Flags are on by default in specs. This flow is Doorkeeper's, so revocation must not call IAM.
    stub_feature_flags(iam_svc_oauth: false)
    sign_in(user)
  end

  def active_grant
    Authz::OauthConsentGrant.active_for_user_and_application(user.id, application.id)
  end

  def code_from(location)
    Addressable::URI.parse(location).query_values['code']
  end

  def exchange_code(code)
    post oauth_token_path, params: client_params.merge(
      grant_type: 'authorization_code', redirect_uri: application.redirect_uri, code: code
    )
    json_response
  end

  def refresh_token(refresh_token, extra_params = {})
    post oauth_token_path, params: client_params.merge(
      grant_type: 'refresh_token', refresh_token: refresh_token
    ).merge(extra_params)
    json_response
  end

  def get_group(group, access_token)
    get "/api/v4/groups/#{group.id}", headers: { 'Authorization' => "Bearer #{access_token}" }
  end

  it 'records the consent, mints granular tokens, keeps them granular on refresh and enforces the grant' do
    post '/oauth/authorize', params: authorization_params

    expect(response).to have_gitlab_http_status(:found)
    expect(active_grant).to be_doorkeeper

    token_response = exchange_code(code_from(response.location))

    expect(response).to have_gitlab_http_status(:ok)
    expect(token_response['scope']).to eq('granular')

    get_group(group, token_response['access_token'])
    expect(response).to have_gitlab_http_status(:ok)
    expect(json_response['id']).to eq(group.id)

    get_group(other_group, token_response['access_token'])
    expect(response).to have_gitlab_http_status(:forbidden)

    refreshed_response = refresh_token(token_response['refresh_token'])
    expect(response).to have_gitlab_http_status(:ok)
    expect(refreshed_response['scope']).to eq('granular')

    refresh_token(refreshed_response['refresh_token'], scope: 'granular api')
    expect(response).to have_gitlab_http_status(:bad_request)
    expect(json_response['error']).to eq('invalid_scope')

    delete oauth_authorized_application_path(application)
    expect(response).to have_gitlab_http_status(:found)
    expect(active_grant).to be_nil

    get_group(group, refreshed_response['access_token'])
    expect(response).to have_gitlab_http_status(:unauthorized)
  end

  context 'when the application is trusted' do
    before do
      application.update!(trusted: true)
    end

    it 'records the consent without a screen and mints a granular token' do
      get '/oauth/authorize', params: authorization_params

      expect(response).to have_gitlab_http_status(:ok)
      expect(active_grant).to be_trusted_auto_grant

      code = response.body[/code=([^&"'\s]+)/, 1]
      token_response = exchange_code(code)

      expect(response).to have_gitlab_http_status(:ok)
      expect(token_response['scope']).to eq('granular')

      get_group(group, token_response['access_token'])
      expect(response).to have_gitlab_http_status(:ok)
    end
  end

  context 'when a group owner declares the set through the group create path' do
    let_it_be(:owner) { create(:user, organizations: [organization], owner_of: group) }
    let_it_be(:project) { create(:project, group: group) }
    let_it_be(:outside_project) { create(:project, group: other_group) }

    let(:granular_scopes) do
      {
        '0' => { access: 'USER', permissions: ['execute_mcp_tool'] },
        '1' => { access: 'SELECTED_MEMBERSHIPS', permissions: ['read_project'],
                 resource_ids: [group.to_global_id.to_s] }
      }
    end

    def create_group_application(name, granular_scopes: nil)
      attributes = { name: name, redirect_uri: 'https://example.com/oauth/callback', scopes: ['api'] }
      attributes[:granular_scopes] = granular_scopes if granular_scopes

      sign_in(owner)
      post group_settings_applications_path(group), params: { authn_oauth_application: attributes }
      # A refused create also renders with 200, so check that the application was saved.
      expect(flash[:notice]).to eq(I18n.t(:notice, scope: [:doorkeeper, :flash, :applications, :create]))
      sign_out(owner)
      sign_in(user)

      # The secret is stored hashed, so issue a new one to authenticate the token exchange with.
      Authn::OauthApplication.find_by!(name: name).tap do |app|
        app.renew_secret
        app.save!
      end
    end

    def authorize_and_exchange(app)
      post '/oauth/authorize', params: {
        client_id: app.uid, response_type: 'code', redirect_uri: app.redirect_uri, scope: 'api'
      }
      expect(response).to have_gitlab_http_status(:found)

      post oauth_token_path, params: {
        client_id: app.uid, client_secret: app.plaintext_secret, grant_type: 'authorization_code',
        redirect_uri: app.redirect_uri, code: code_from(response.location)
      }
      expect(response).to have_gitlab_http_status(:ok)
      json_response
    end

    def declared_set(scopes)
      scopes.map { |scope| [scope.access, scope.namespace_id, scope.permissions.map(&:to_s).sort] }
    end

    def get_project(project, access_token)
      get "/api/v4/projects/#{project.id}", headers: { 'Authorization' => "Bearer #{access_token}" }
    end

    it 'mints a token that carries only the declared set and leaves a legacy application unaffected' do
      granular_application = create_group_application('Granular MCP application', granular_scopes: granular_scopes)
      legacy_application = create_group_application('Legacy application')

      expect(declared_set(granular_application.granular_scopes)).to contain_exactly(
        ['user', nil, ['execute_mcp_tool']], ['selected_memberships', group.id, ['read_project']]
      )
      expect(legacy_application.granular_scopes).to be_empty

      token = authorize_and_exchange(granular_application)

      expect(token['scope']).to eq('granular')
      grant = Authz::OauthConsentGrant.active_for_user_and_application(user.id, granular_application.id)
      expect(declared_set(grant.granular_scopes)).to match_array(declared_set(granular_application.granular_scopes))

      get_project(project, token['access_token'])
      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['id']).to eq(project.id)

      get_group(group, token['access_token'])
      expect(response).to have_gitlab_http_status(:forbidden)

      get_project(outside_project, token['access_token'])
      expect(response).to have_gitlab_http_status(:forbidden)

      legacy_token = authorize_and_exchange(legacy_application)

      expect(legacy_token['scope']).to eq('api')
      expect(Authz::OauthConsentGrant.active_for_user_and_application(user.id, legacy_application.id)).to be_nil

      get_group(group, legacy_token['access_token'])
      expect(response).to have_gitlab_http_status(:ok)

      get_project(outside_project, legacy_token['access_token'])
      expect(response).to have_gitlab_http_status(:ok)
    end
  end

  context 'when the granular_oauth_tokens feature flag is disabled' do
    before do
      stub_feature_flags(granular_oauth_tokens: false)
    end

    it 'mints a legacy token and records no consent grant' do
      post '/oauth/authorize', params: authorization_params

      token_response = exchange_code(code_from(response.location))

      expect(token_response['scope']).to eq('api')
      expect(active_grant).to be_nil
    end
  end
end
