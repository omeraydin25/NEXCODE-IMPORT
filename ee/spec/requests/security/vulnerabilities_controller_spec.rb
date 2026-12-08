# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::VulnerabilitiesController, feature_category: :vulnerability_management do
  let_it_be(:user) { create(:user) }

  describe 'GET /-/security/vulnerabilities' do
    subject(:show_vulnerability_dashboard) { get security_vulnerabilities_path }

    it_behaves_like Security::ApplicationController do
      let(:security_application_controller_child_action) do
        show_vulnerability_dashboard
      end
    end

    context 'when security dashboard feature' do
      before do
        sign_in(user)
      end

      context 'when it is enabled' do
        before do
          stub_licensed_features(security_dashboard: true)
        end

        it 'renders the element the vulnerability report mounts into' do
          show_vulnerability_dashboard

          expect(response.body).to have_css('#js-vulnerabilities')
        end

        it_behaves_like 'tracks govern usage event', 'security_vulnerabilities' do
          let(:request) { show_vulnerability_dashboard }
        end

        shared_examples 'resolveVulnerabilityWithAi ability' do |allowed|
          before do
            allow(Ability).to receive(:allowed?).and_call_original
            allow_next_instance_of(InstanceSecurityDashboard) do |dashboard|
              allow(Ability).to receive(:allowed?).with(user, :resolve_vulnerability_with_ai,
                dashboard).and_return(allowed)
            end
            show_vulnerability_dashboard
          end

          it "sets the frontend ability to #{allowed}" do
            expect(response.body).to have_pushed_frontend_ability(resolveVulnerabilityWithAi: allowed)
          end
        end

        context "when resolveVulnerabilityWithAi ability is allowed" do
          it_behaves_like 'resolveVulnerabilityWithAi ability', true
        end

        context "when resolveVulnerabilityWithAi ability is not allowed" do
          it_behaves_like 'resolveVulnerabilityWithAi ability', false
        end

        it 'records correct events and metrics', :clean_gitlab_redis_shared_state do
          expect { show_vulnerability_dashboard }
            .to trigger_internal_events('visit_vulnerability_report')
            .with(user: user)
            .and increment_usage_metrics(
              'counts.count_total_visit_vulnerability_report',
              'counts.count_total_visit_vulnerability_report_monthly',
              'counts.count_total_visit_vulnerability_report_weekly',
              'redis_hll_counters.count_distinct_user_id_from_visit_vulnerability_report_monthly',
              'redis_hll_counters.count_distinct_user_id_from_visit_vulnerability_report_weekly'
            ).and not_increment_usage_metrics(
              'redis_hll_counters.count_distinct_project_id_from_visit_vulnerability_report_monthly',
              'redis_hll_counters.count_distinct_project_id_from_visit_vulnerability_report_weekly',
              'redis_hll_counters.count_distinct_namespace_id_from_visit_vulnerability_report_weekly',
              'redis_hll_counters.count_distinct_namespace_id_from_visit_vulnerability_report_monthly'
            )
        end
      end

      context 'when it is disabled' do
        it 'responds with not found' do
          show_vulnerability_dashboard

          expect(response).to have_gitlab_http_status(:not_found)
          expect(response.body).to include(s_('404|404: Page not found'))
        end

        it_behaves_like "doesn't track govern usage event", 'users_visiting_security_vulnerabilities' do
          let(:request) { show_vulnerability_dashboard }
        end
      end
    end
  end
end
