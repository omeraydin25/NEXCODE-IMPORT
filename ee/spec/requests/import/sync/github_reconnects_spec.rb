# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'GitHub updates reconnect callback', :aggregate_failures, feature_category: :importers do
  let_it_be(:project) { create(:project, import_type: 'github') }
  let_it_be(:maintainer) { create(:user, maintainer_of: project) }
  let_it_be_with_reload(:repository) do
    create(:import_sync_repository, :token_revoked, project: project, provider_account_login: 'octocat')
  end

  let(:settings_url) { project_settings_repository_path(project, anchor: 'github-updates') }
  let(:callback_path) { users_import_github_sync_reconnect_callback_path }
  let(:token_url) { 'https://github.com/login/oauth/access_token' }
  let(:oauth_config) do
    Gitlab::Configs::Options.build(
      'app_id' => 'app-id',
      'app_secret' => 'app-secret',
      'args' => {
        'client_options' => {
          'site' => 'https://github.com',
          'authorize_url' => '/login/oauth/authorize',
          'token_url' => '/login/oauth/access_token'
        }
      }
    )
  end

  let(:service_response) { ServiceResponse.success }
  let(:reconnect_service) { instance_double(Import::Sync::Github::Oauth::ReconnectService, execute: service_response) }

  before do
    allow(Gitlab::Auth::OAuth::Provider).to receive(:config_for).with('github').and_return(oauth_config)
    allow(Import::Sync::Github::Oauth::ReconnectService).to receive(:new).and_return(reconnect_service)
    stub_request(:post, token_url).to_return(
      status: 200,
      headers: { 'Content-Type' => 'application/json' },
      body: { access_token: 'new-access-token', token_type: 'bearer', scope: 'repo,read:org' }.to_json
    )

    sign_in(maintainer)
  end

  def start_reconnect
    post reconnect_project_github_updates_path(project)

    Rack::Utils.parse_query(URI.parse(response.location).query)
  end

  it 'reconnects with the new token and returns to the settings' do
    authorization = start_reconnect

    get callback_path, params: { state: authorization['state'], code: 'github-code' }

    expect(response).to redirect_to(settings_url)
    expect(flash[:notice]).to eq(
      s_('GithubUpdatesSettings|GitHub is reconnected. GitLab is checking GitHub for changes.')
    )
    expect(Import::Sync::Github::Oauth::ReconnectService).to have_received(:new).with(
      repository, current_user: maintainer, token: having_attributes(token: 'new-access-token')
    )
    expect(
      a_request(:post, token_url).with do |request|
        body = Rack::Utils.parse_query(request.body)
        challenge = Base64.urlsafe_encode64(OpenSSL::Digest::SHA256.digest(body['code_verifier']), padding: false)

        body['code'] == 'github-code' && challenge == authorization['code_challenge']
      end
    ).to have_been_made.once
  end

  context 'when impersonating with github_import_reuse_user_credential on' do
    before do
      stub_feature_flags(github_import_reuse_user_credential: true)
      allow_next_instance_of(Import::Sync::GithubReconnectsController) do |controller|
        allow(controller).to receive(:impersonation_in_progress?).and_return(true)
      end
    end

    it 'refuses the reconnect before exchanging the code' do
      authorization = start_reconnect

      get callback_path, params: { state: authorization['state'], code: 'github-code' }

      expect(response).to redirect_to(settings_url)
      expect(flash[:alert]).to eq(s_('GithubUpdatesSettings|Stop impersonating this user to reconnect GitHub.'))
      expect(a_request(:post, token_url)).not_to have_been_made
      expect(Import::Sync::Github::Oauth::ReconnectService).not_to have_received(:new)
    end
  end

  context 'when impersonating with github_import_reuse_user_credential off' do
    before do
      stub_feature_flags(github_import_reuse_user_credential: false)
      allow_next_instance_of(Import::Sync::GithubReconnectsController) do |controller|
        allow(controller).to receive(:impersonation_in_progress?).and_return(true)
      end
    end

    it 'reconnects as before' do
      authorization = start_reconnect

      get callback_path, params: { state: authorization['state'], code: 'github-code' }

      expect(response).to redirect_to(settings_url)
      expect(Import::Sync::Github::Oauth::ReconnectService).to have_received(:new)
    end
  end

  it 'accepts each authorization only once' do
    authorization = start_reconnect
    get callback_path, params: { state: authorization['state'], code: 'github-code' }

    get callback_path, params: { state: authorization['state'], code: 'github-code' }

    expect(response).to have_gitlab_http_status(:not_found)
    expect(reconnect_service).to have_received(:execute).once
  end

  context 'when the token belongs to a different GitHub account' do
    let(:service_response) do
      ServiceResponse.error(message: 'GitHub account does not match', reason: :account_mismatch)
    end

    it 'names the GitHub account to authorize' do
      get callback_path, params: { state: start_reconnect['state'], code: 'github-code' }

      expect(response).to redirect_to(settings_url)
      expect(flash[:alert]).to eq(
        format(
          s_('GithubUpdatesSettings|Authorize the GitHub account %{login} that set up these updates, then try again.'),
          login: 'octocat'
        )
      )
    end
  end

  context 'when the reconnect fails' do
    let(:service_response) { ServiceResponse.error(message: 'Not Found', reason: :provider_error) }

    it 'returns to the settings with an error' do
      get callback_path, params: { state: start_reconnect['state'], code: 'github-code' }

      expect(response).to redirect_to(settings_url)
      expect(flash[:alert]).to eq(s_("GithubUpdatesSettings|GitLab couldn't reconnect GitHub. Try again."))
    end
  end

  shared_examples 'a callback that does not reconnect' do
    it 'returns to the settings with an error without reconnecting' do
      expect(response).to redirect_to(settings_url)
      expect(flash[:alert]).to eq(s_("GithubUpdatesSettings|GitLab couldn't reconnect GitHub. Try again."))
      expect(Import::Sync::Github::Oauth::ReconnectService).not_to have_received(:new)
    end
  end

  context 'when the state does not match' do
    before do
      start_reconnect
      get callback_path, params: { state: 'forged-state', code: 'github-code' }
    end

    it_behaves_like 'a callback that does not reconnect'

    it 'does not exchange the code' do
      expect(a_request(:post, token_url)).not_to have_been_made
    end
  end

  context 'when the user did not authorize GitHub' do
    before do
      get callback_path, params: { state: start_reconnect['state'], error: 'access_denied' }
    end

    it_behaves_like 'a callback that does not reconnect'
  end

  context 'when GitHub rejects the code' do
    before do
      stub_request(:post, token_url).to_return(
        status: 200,
        headers: { 'Content-Type' => 'application/json' },
        body: { error: 'bad_verification_code' }.to_json
      )

      get callback_path, params: { state: start_reconnect['state'], code: 'github-code' }
    end

    it_behaves_like 'a callback that does not reconnect'
  end

  context 'when the GitHub OAuth app was removed after the reconnect started' do
    before do
      authorization = start_reconnect
      allow(Gitlab::GithubImport::OauthClient).to receive(:build).and_return(nil)

      get callback_path, params: { state: authorization['state'], code: 'github-code' }
    end

    it_behaves_like 'a callback that does not reconnect'
  end

  context 'when no reconnect was started' do
    it 'does not find the page' do
      get callback_path, params: { state: 'state', code: 'github-code' }

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end

  context 'when GitHub updates were removed after the reconnect started' do
    it 'does not find the page' do
      authorization = start_reconnect
      repository.destroy!

      get callback_path, params: { state: authorization['state'], code: 'github-code' }

      expect(response).to have_gitlab_http_status(:not_found)
      expect(Import::Sync::Github::Oauth::ReconnectService).not_to have_received(:new)
    end
  end

  context 'when the project was archived after the reconnect started' do
    it 'does not find the page' do
      authorization = start_reconnect
      Project.find(project.id).update!(archived: true)

      get callback_path, params: { state: authorization['state'], code: 'github-code' }

      expect(response).to have_gitlab_http_status(:not_found)
      expect(Import::Sync::Github::Oauth::ReconnectService).not_to have_received(:new)
    end
  end

  context 'when the user is not signed in' do
    it 'redirects to sign in' do
      sign_out(maintainer)

      get callback_path, params: { state: 'state', code: 'github-code' }

      expect(response).to redirect_to(new_user_session_path)
    end
  end
end
