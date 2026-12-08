# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Integrations::SlackInstallation::GroupService, feature_category: :integrations do
  let_it_be_with_refind(:group) { create(:group) }
  let_it_be(:user) { create(:user, owner_of: group) }
  let(:params) { {} }

  subject(:service) { described_class.new(group, current_user: user, params: params) }

  it_behaves_like Integrations::SlackInstallation::BaseService do
    let(:installation_alias) { group.full_path }
    let(:integration) { Integrations::GitlabSlackApplication.for_group(group).first }
    let(:redirect_url) { Gitlab::Routing.url_helpers.slack_auth_group_settings_slack_url(group) }
    let(:enqueues_propagation_worker) { true }

    def create_gitlab_slack_application_integration!
      Integrations::GitlabSlackApplication.create!(group: group)
    end
  end

  it_behaves_like "handle alias conflicts" do
    let(:installation_alias) { group.full_path }
    let(:integration) { Integrations::GitlabSlackApplication.for_group(group).first }
    let(:redirect_url) { Gitlab::Routing.url_helpers.slack_auth_group_settings_slack_url(group) }

    def create_gitlab_slack_application_integration!
      Integrations::GitlabSlackApplication.create!(group: group)
    end
  end

  context 'without update_integration' do
    before do
      stub_application_setting(slack_app_enabled: true)
      stub_ability(user, group, update_integration: false)
    end

    it 'returns an unauthorized error' do
      result = service.execute

      expect(result).to be_error
      expect(result.message).to eq('Unauthorized')
    end
  end
end
