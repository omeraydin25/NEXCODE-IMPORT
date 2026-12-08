# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Admin::RunnersController, :enable_admin_mode, feature_category: :fleet_visibility do
  let_it_be_with_refind(:user) { create(:user) }
  let_it_be(:admin) { create(:admin) }
  let_it_be(:runner) { create(:ci_runner) }

  subject { response }

  before do
    stub_licensed_features(
      custom_roles: true,
      runner_performance_insights: true,
      runner_upgrade_management: true,
      runner_maintenance_note: true
    )

    sign_in(user)
  end

  describe 'GET /admin/runners/:id/edit' do
    context 'with a non-admin user' do
      before do
        get edit_admin_runner_path(runner)
      end

      it { is_expected.to have_gitlab_http_status(:not_found) }
    end

    context 'with an admin user' do
      before do
        sign_in(admin)

        get edit_admin_runner_path(runner)
      end

      it 'enables runner_maintenance_note licensed feature' do
        expect(response.body).to have_pushed_licensed_features(runnerMaintenanceNote: true)
      end
    end
  end

  shared_examples 'accessible when user has read_admin_cicd ability through a custom role' do
    context 'when user has read_admin_cicd ability through a custom role' do
      let_it_be_with_refind(:role) { create(:admin_member_role, :read_admin_cicd, user: user) }

      it { is_expected.to have_gitlab_http_status(:ok) }
    end
  end

  describe 'GET /admin/runners' do
    context 'with a non-admin user' do
      before do
        get admin_runners_path
      end

      it { is_expected.to have_gitlab_http_status(:not_found) }

      it_behaves_like 'accessible when user has read_admin_cicd ability through a custom role'
    end

    context 'with an admin user' do
      before do
        sign_in(admin)
      end

      it 'enables runner_performance_insights and runner_upgrade_management licensed feature' do
        get admin_runners_path

        expect(response.body).to have_pushed_licensed_features(
          runnerPerformanceInsights: true,
          runnerUpgradeManagement: true
        )
      end

      context 'when fetching runner releases is disabled' do
        before do
          stub_application_setting(update_runner_versions_enabled: false)
        end

        it 'enables only runner_performance_insights licensed feature' do
          get admin_runners_path

          expect(response.body).to have_pushed_licensed_features(runnerPerformanceInsights: true)
          expect(response.body).not_to have_pushed_licensed_features(runnerUpgradeManagement: true)
        end
      end
    end
  end

  describe 'GET /admin/runners/:id' do
    context 'with a non-admin user' do
      before do
        get admin_runner_path(runner)
      end

      it { is_expected.to have_gitlab_http_status(:not_found) }

      it_behaves_like 'accessible when user has read_admin_cicd ability through a custom role'
    end

    context 'with an admin user' do
      before do
        sign_in(admin)
      end

      it 'enables runner_upgrade_management, runner_maintenance_note licensed features' do
        get admin_runner_path(runner)

        expect(response.body).to have_pushed_licensed_features(
          runnerUpgradeManagement: true,
          runnerMaintenanceNote: true
        )
      end

      context 'when fetching runner releases is disabled' do
        before do
          stub_application_setting(update_runner_versions_enabled: false)
        end

        it 'enables only runner_maintenance_note licensed feature' do
          get admin_runner_path(runner)

          expect(response.body).to have_pushed_licensed_features(runnerMaintenanceNote: true)
          expect(response.body).not_to have_pushed_licensed_features(runnerUpgradeManagement: true)
        end
      end
    end
  end

  describe 'GET /admin/runners/dashboard' do
    context 'with a non-admin user' do
      before do
        get dashboard_admin_runners_path
      end

      it { is_expected.to have_gitlab_http_status(:not_found) }

      it_behaves_like 'accessible when user has read_admin_cicd ability through a custom role'
    end

    context 'with an admin user' do
      before do
        sign_in(admin)

        stub_licensed_features(runner_performance_insights: runner_performance_insights)

        get dashboard_admin_runners_path
      end

      context 'when licensed' do
        let(:runner_performance_insights) { true }

        it 'shows dashboard page' do
          expect(response).to have_gitlab_http_status(:ok)
        end
      end

      context 'when unlicensed' do
        let(:runner_performance_insights) { false }

        it 'returns a 404' do
          expect(response).to have_gitlab_http_status(:not_found)
        end
      end
    end
  end
end
