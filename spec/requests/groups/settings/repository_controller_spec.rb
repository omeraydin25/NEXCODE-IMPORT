# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::Settings::RepositoryController, feature_category: :continuous_delivery do
  let_it_be(:group) { create(:group) }
  let_it_be(:user) { create(:user, owner_of: group) }

  before do
    sign_in(user)
  end

  describe 'POST /groups/:group/-/settings/repository/deploy_token/create' do
    let(:good_deploy_token_params) do
      {
        name: 'name',
        expires_at: 1.day.from_now.to_datetime.to_s,
        username: 'deployer',
        read_repository: '1',
        deploy_token_type: DeployToken.deploy_token_types[:group_type]
      }
    end

    subject(:create_deploy_token) do
      post create_deploy_token_group_settings_repository_path(group),
        params: { deploy_token: deploy_token_params },
        as: :json
    end

    context 'with a good request' do
      let(:deploy_token_params) { good_deploy_token_params }
      let(:expected_response) do
        {
          'id' => be_a(Integer),
          'name' => deploy_token_params[:name],
          'username' => deploy_token_params[:username],
          'expires_at' => Time.zone.parse(deploy_token_params[:expires_at]),
          'token' => be_a(String),
          'expired' => false,
          'revoked' => false,
          'scopes' => deploy_token_params.inject([]) do |scopes, kv|
            key, value = kv
            key.to_s.start_with?('read_') && value.to_i != 0 ? scopes << key.to_s : scopes
          end
        }
      end

      it 'creates the deploy token' do
        create_deploy_token

        expect(response).to have_gitlab_http_status(:created)
        expect(response).to match_response_schema('public_api/v4/deploy_token')
        expect(json_response).to match(expected_response)
      end
    end

    context 'with a bad request' do
      let(:deploy_token_params) { good_deploy_token_params.except(:read_repository) }
      let(:expected_response) { { 'message' => "Scopes can't be blank" } }

      it 'does not create the deploy token' do
        create_deploy_token

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response).to match(expected_response)
      end
    end

    context 'with an invalid request' do
      let(:deploy_token_params) { good_deploy_token_params.except(:name) }

      it 'raises a validation error' do
        expect { create_deploy_token }.to raise_error(ActiveRecord::StatementInvalid)
      end
    end
  end
end
