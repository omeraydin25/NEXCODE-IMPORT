# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'User spoofs their IP', feature_category: :user_management do
  # Production renders exceptions in ActionDispatch::ShowExceptions instead of re-raising them.
  before do
    allow(Rails.application).to receive(:env_config).and_return(
      Rails.application.env_config.merge(
        'action_dispatch.show_exceptions' => :all,
        'action_dispatch.show_detailed_exceptions' => false
      )
    )
  end

  it 'returns a 400 error', :aggregate_failures do
    get '/nonexistent', headers: { 'Client-Ip' => '1.2.3.4', 'X-Forwarded-For' => '5.6.7.8' }

    expect(response).to have_gitlab_http_status(:bad_request)
    expect(response.body).to eq('Bad Request')
  end

  context 'when the return_bad_request_for_ip_spoofing flag is disabled' do
    before do
      stub_feature_flags(return_bad_request_for_ip_spoofing: false)
    end

    it 'returns a 500 error' do
      get '/nonexistent', headers: { 'Client-Ip' => '1.2.3.4', 'X-Forwarded-For' => '5.6.7.8' }

      expect(response).to have_gitlab_http_status(:internal_server_error)
    end
  end
end
