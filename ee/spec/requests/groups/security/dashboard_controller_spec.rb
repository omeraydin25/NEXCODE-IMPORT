# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::Security::DashboardController, feature_category: :vulnerability_management do
  let(:user) { create(:user) }
  let(:group) { create(:group) }

  before do
    sign_in(user)
  end

  describe 'GET /groups/:group_id/-/security/dashboard' do
    subject(:show_security_dashboard) { get group_security_dashboard_path(group) }

    context 'when security dashboard feature is enabled' do
      before do
        stub_licensed_features(security_dashboard: true)
      end

      context 'and user is allowed to access group security dashboard' do
        before do
          group.add_developer(user)
        end

        context 'when upgraded dashboard is available' do
          before do
            allow(::Search::Elastic::VulnerabilityIndexHelper)
              .to receive(:advanced_vulnerability_management_allowed?).and_return(true)
          end

          it 'renders the security dashboard', :aggregate_failures do
            show_security_dashboard

            expect(response).to have_gitlab_http_status(:ok)
            expect(response.body).to have_css('[data-testid="group-security-dashboard"] #js-group-security-dashboard')
          end

          it_behaves_like 'tracks govern usage event', 'security_dashboard' do
            let(:request) { show_security_dashboard }
          end

          it_behaves_like 'internal event tracking' do
            let(:event) { 'visit_upgraded_security_dashboard' }
            let(:namespace) { group }
            let(:category) { described_class.name }

            subject(:service_action) { show_security_dashboard }
          end

          it 'does not track visit_security_dashboard event' do
            expect { show_security_dashboard }.not_to trigger_internal_events('visit_security_dashboard')
          end
        end
      end

      context 'when user is not allowed to access group security dashboard' do
        it 'returns not found' do
          show_security_dashboard

          expect(response).to have_gitlab_http_status(:not_found)
        end

        it_behaves_like "doesn't track govern usage event", 'security_dashboard' do
          let(:request) { show_security_dashboard }
        end

        it 'does not track visit_security_dashboard event' do
          expect { show_security_dashboard }.not_to trigger_internal_events('visit_security_dashboard')
        end

        it 'does not track visit_upgraded_security_dashboard event' do
          expect { show_security_dashboard }.not_to trigger_internal_events('visit_upgraded_security_dashboard')
        end
      end
    end

    context 'when security dashboard feature is disabled' do
      it 'returns not found' do
        show_security_dashboard

        expect(response).to have_gitlab_http_status(:not_found)
      end

      it_behaves_like "doesn't track govern usage event", 'security_dashboard' do
        let(:request) { show_security_dashboard }
      end

      it 'does not track visit_security_dashboard event' do
        expect { show_security_dashboard }.not_to trigger_internal_events('visit_security_dashboard')
      end

      it 'does not track visit_upgraded_security_dashboard event' do
        expect { show_security_dashboard }.not_to trigger_internal_events('visit_upgraded_security_dashboard')
      end
    end
  end
end
