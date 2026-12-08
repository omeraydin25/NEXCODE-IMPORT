# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Dependency proxy for containers session handling', feature_category: :virtual_registry do
  include DependencyProxyHelpers

  let_it_be_with_reload(:user) { create(:user) }
  let_it_be(:group) { create(:group, :private, developers: user) }

  let(:jwt) { build_jwt(user) }
  let(:path) { "/v2/#{group.full_path}/dependency_proxy/containers/alpine/manifests/latest" }

  subject(:request_manifest) { get path, headers: { 'Authorization' => "Bearer #{jwt.encoded}" } }

  before do
    stub_config(dependency_proxy: { enabled: true })
  end

  shared_examples 'a response without a session cookie' do
    it 'does not commit a session' do
      request_manifest

      expect(response.headers['Set-Cookie'].to_s).not_to include(Gitlab::Application.config.session_options[:key])
      expect(session.to_hash.keys.grep(/warden\.user/)).to be_empty
    end
  end

  # A redirect gate halts the request before a later before_action could skip the session.
  context 'when the user must set up two-factor authentication' do
    before do
      stub_application_setting(require_two_factor_authentication: true, two_factor_grace_period: 0)
      user.update!(otp_grace_period_started_at: 1.day.ago)
    end

    it 'redirects to the two-factor setup page' do
      request_manifest

      expect(response).to redirect_to(profile_two_factor_auth_path)
    end

    it_behaves_like 'a response without a session cookie'
  end

  context 'when the user must accept the terms' do
    before do
      stub_application_setting(enforce_terms: true)
      create(:term)
    end

    it 'redirects to the terms page' do
      request_manifest

      expect(response).to have_gitlab_http_status(:found)
    end

    it_behaves_like 'a response without a session cookie'
  end
end
