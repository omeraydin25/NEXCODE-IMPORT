# frozen_string_literal: true

require 'spec_helper'

RSpec.describe CiCd::GithubIntegrationSetupService, feature_category: :continuous_integration do
  let(:repo_full_name) { "MyUser/my-project" }
  let(:api_token) { "abcdefghijk123" }
  let(:import_url) { "https://#{api_token}@github.com/#{repo_full_name}.git" }
  let(:credentials) { { user: api_token } }
  let(:project) do
    create(
      :project,
      import_source: repo_full_name,
      import_url: import_url,
      import_data_attributes: { credentials: credentials }
    )
  end

  subject(:service) { described_class.new(project) }

  before do
    service.execute
  end

  describe 'sets up GitHub service integration' do
    let(:integration) { project.github_integration }

    specify 'with API token' do
      expect(integration.token).to eq api_token
    end

    specify 'with repo URL' do
      expect(integration.repository_url).to eq 'https://github.com/MyUser/my-project'
    end

    specify 'with static_context' do
      expect(integration.static_context).to be true
    end
  end

  context 'with a linked user credential' do
    let(:user) { create(:user) }
    let(:credential) { create(:import_user_credential, user: user, access_token: 'linked-token') }
    let(:project) do
      create(
        :project,
        creator: user,
        import_source: repo_full_name,
        import_url: import_url,
        import_data_attributes: { credentials: credentials, data: { 'user_credential_id' => credential.id } }
      )
    end

    it 'uses the linked credential token' do
      expect(project.github_integration.token).to eq 'linked-token'
    end
  end
end
