# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::Security::SastConfigurationController,
  feature_category: :static_application_security_testing do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, namespace: group) }
  let_it_be(:developer) { create(:user, developer_of: group) }
  let_it_be(:guest) { create(:user, guest_of: group) }

  before do
    stub_licensed_features(security_dashboard: true)
  end

  describe 'GET /:namespace/:project/-/security/configuration/sast' do
    subject(:request) { get project_security_configuration_sast_path(project) }

    include_context '"Security and compliance" permissions' do
      let(:valid_request) { request }

      before_request do
        sign_in(developer)
      end
    end

    it_behaves_like SecurityDashboardsPermissions do
      let(:vulnerable) { project }
      let(:security_dashboard_action) { request }
    end

    context 'with authorized user' do
      before do
        sign_in(developer)
      end

      it 'renders the SAST configuration page' do
        request

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).to have_css('.js-sast-configuration')
      end
    end

    context 'with a user who cannot read the security configuration' do
      let_it_be(:auditor) { create(:auditor) }

      before do
        stub_licensed_features(security_dashboard: true, auditor_user: true)
        sign_in(auditor)
      end

      it 'returns a 403' do
        request

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'with unauthorized user' do
      before do
        sign_in(guest)
      end

      it 'returns a 403' do
        request

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end
  end
end
