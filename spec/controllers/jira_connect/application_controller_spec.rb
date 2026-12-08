# frozen_string_literal: true

require 'spec_helper'

RSpec.describe JiraConnect::ApplicationController, feature_category: :integrations do
  controller(described_class) do
    skip_before_action :verify_atlassian_jwt!

    def index
      head(forge_invocation_token ? :ok : :forbidden)
    end
  end

  it 'ignores a Forge Invocation Token on an action that does not accept one', :aggregate_failures do
    expect(Atlassian::Forge::InvocationToken).not_to receive(:verified)

    request.headers['Authorization'] = 'Bearer token'
    get :index

    expect(response).to have_gitlab_http_status(:forbidden)
  end
end
