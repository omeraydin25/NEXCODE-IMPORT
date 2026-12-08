# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::DashboardController, feature_category: :vulnerability_management do
  let_it_be(:user) { create(:user) }

  describe 'GET /-/security/dashboard' do
    subject(:show_security_dashboard) { get security_dashboard_path }

    it_behaves_like Security::ApplicationController do
      let(:security_application_controller_child_action) do
        get security_dashboard_path
      end
    end

    context 'when security dashboard feature is enabled' do
      before do
        sign_in(user)
        stub_licensed_features(security_dashboard: true)
      end

      it 'renders the element the dashboard mounts into' do
        show_security_dashboard

        expect(response.body).to have_css('#js-security')
      end

      it_behaves_like 'internal event tracking' do
        let(:event) { 'visit_security_center' }
        let(:category) { described_class.name }

        subject(:service_action) { show_security_dashboard }
      end
    end

    context 'when security dashboard feature is disabled' do
      before do
        sign_in(user)
      end

      it 'responds with not found' do
        show_security_dashboard

        expect(response).to have_gitlab_http_status(:not_found)
        expect(response.body).to include(s_('404|404: Page not found'))
      end

      it 'does not record events or metrics' do
        expect { show_security_dashboard }
          .to not_trigger_internal_events('visit_security_center')
      end
    end
  end
end
