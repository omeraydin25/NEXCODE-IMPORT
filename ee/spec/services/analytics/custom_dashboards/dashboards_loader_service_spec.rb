# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::CustomDashboards::DashboardsLoaderService, feature_category: :custom_dashboards_foundation do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:user) { create(:user) }
  let_it_be(:org_user) { create(:organization_user, organization: organization, user: user) }
  let_it_be(:db_dashboard) do
    create(:dashboard, organization: organization, namespace: nil, name: 'Sales Dashboard')
  end

  let(:params) { {} }
  let(:system_dashboard) do
    Analytics::CustomDashboards::SystemDashboard.new(
      slug: 'duo_and_sdlc_trends',
      config: { 'title' => 'GitLab Duo and SDLC trends' }
    )
  end

  before do
    allow(Analytics::CustomDashboards::SystemDashboardsLoader).to receive(:all).and_return([system_dashboard])
  end

  describe '#execute' do
    subject(:result) do
      described_class.new(user, organization: organization, params: params).execute
    end

    it { is_expected.to include(db_dashboard, system_dashboard) }

    it 'returns system dashboards before db dashboards' do
      expect(result.first).to eq(system_dashboard)
      expect(result.last).to eq(db_dashboard)
    end

    context 'when a system dashboard declares a constraint' do
      let(:system_dashboard) do
        Analytics::CustomDashboards::SystemDashboard.new(
          slug: 'duo_and_sdlc_trends',
          config: {
            'title' => 'GitLab Duo and SDLC trends',
            'constraints' => { 'data' => ['clickhouse'] }
          }
        )
      end

      before do
        allow(::Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(clickhouse_enabled)
      end

      context 'when the constraint is met' do
        let(:clickhouse_enabled) { true }

        it { is_expected.to include(system_dashboard) }
      end

      context 'when the constraint is not met' do
        let(:clickhouse_enabled) { false }

        it 'leaves the dashboard out' do
          expect(result).to contain_exactly(db_dashboard)
        end
      end
    end

    # A dashboard kept with its schema errors can carry a constraint value the schema would
    # have rejected; the page must hide it, not fail.
    context 'when a system dashboard declares a constraint the schema would reject' do
      let(:system_dashboard) do
        Analytics::CustomDashboards::SystemDashboard.new(
          slug: 'broken',
          config: { 'title' => 'Broken', 'constraints' => { 'data' => ['postgres'] } },
          errors: ["property '/constraints/data/0' is not one of: [\"clickhouse\"]"]
        )
      end

      before do
        allow(::Gitlab).to receive(:dev_or_test_env?).and_return(false)
        allow(Gitlab::ErrorTracking).to receive(:track_exception)
      end

      it 'leaves the dashboard out without raising' do
        expect(result).to contain_exactly(db_dashboard)
      end
    end

    context 'when a system dashboard is gated by a feature flag enabled for a root group' do
      let_it_be(:enabled_group) { create(:group) }

      let(:system_dashboard) do
        Analytics::CustomDashboards::SystemDashboard.new(
          slug: 'dap_impact',
          config: { 'title' => 'DAP Impact', 'constraints' => { 'feature_flag' => 'dap_impact_v1' } }
        )
      end

      before do
        stub_feature_flags(dap_impact_v1: enabled_group)
      end

      it 'leaves the dashboard out for a non-member' do
        expect(result).to contain_exactly(db_dashboard)
      end

      context 'when the user is a member of the root group' do
        before_all do
          enabled_group.add_reporter(user)
        end

        it { is_expected.to include(system_dashboard) }
      end
    end

    context 'with the dashboards GitLab ships' do
      let(:system_dashboard_slugs) { result.select(&:system?).map(&:slug) }

      before do
        allow(::Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(true)
        allow(Analytics::CustomDashboards::SystemDashboardsLoader).to receive(:all).and_call_original
      end

      it 'includes DAP Impact alongside the other dashboards' do
        expect(system_dashboard_slugs).to include('dap_impact', 'duo_and_sdlc_trends')
      end

      context 'with sf_impact_m1' do
        it 'lists Software Factory Impact when the flag is enabled for the user' do
          stub_feature_flags(sf_impact_m1: user)

          expect(system_dashboard_slugs).to include('software_factory_impact')
        end

        it 'leaves Software Factory Impact out when the flag is disabled' do
          stub_feature_flags(sf_impact_m1: false)

          expect(system_dashboard_slugs).not_to include('software_factory_impact')
        end
      end

      context 'with gi_migration_dora_metrics' do
        it 'lists DORA metrics when the flag is enabled for the user' do
          stub_feature_flags(gi_migration_dora_metrics: user)

          expect(system_dashboard_slugs).to include('dora_metrics')
        end

        it 'leaves DORA metrics out when the flag is disabled' do
          stub_feature_flags(gi_migration_dora_metrics: false)

          expect(system_dashboard_slugs).not_to include('dora_metrics')
        end
      end

      context 'when dap_impact_v1 is disabled' do
        before do
          stub_feature_flags(dap_impact_v1: false)
        end

        it 'leaves DAP Impact out and keeps the other dashboards' do
          expect(system_dashboard_slugs).to include('duo_and_sdlc_trends')
          expect(system_dashboard_slugs).not_to include('dap_impact')
        end
      end

      it 'includes merge request analytics' do
        expect(system_dashboard_slugs).to include('merge_request_analytics')
      end

      context 'when gi_migration_merge_request_analytics is disabled' do
        before do
          stub_feature_flags(gi_migration_merge_request_analytics: false)
        end

        it 'leaves merge request analytics out and keeps the other dashboards' do
          expect(system_dashboard_slugs).to include('duo_and_sdlc_trends')
          expect(system_dashboard_slugs).not_to include('merge_request_analytics')
        end
      end

      context 'with the Value stream dashboard licensed' do
        before do
          stub_licensed_features(group_level_analytics_dashboard: true)
        end

        it 'includes the Value stream dashboard' do
          expect(system_dashboard_slugs).to include('value_streams_dashboard')
        end

        context 'when gi_migration_value_streams_dashboard is disabled' do
          before do
            stub_feature_flags(gi_migration_value_streams_dashboard: false)
          end

          it 'leaves the Value stream dashboard out and keeps the other dashboards' do
            expect(system_dashboard_slugs).to include('duo_and_sdlc_trends')
            expect(system_dashboard_slugs).not_to include('value_streams_dashboard')
          end
        end
      end
    end

    context 'when user is not an organization member' do
      let(:non_member) { create(:user) }
      let(:user) { non_member }

      it { is_expected.to be_empty }
    end

    context 'when feature flag is disabled' do
      before do
        stub_feature_flags(custom_dashboard_storage: false)
      end

      it 'returns only built-in dashboards' do
        expect(result).to contain_exactly(system_dashboard)
      end

      context 'with gitlab scope filter' do
        let(:params) { { scope: :gitlab } }

        it { is_expected.to contain_exactly(system_dashboard) }
      end

      context 'with user scope filter' do
        let(:params) { { scope: :user } }

        it { is_expected.to be_empty }
      end

      context 'when user is not an organization member' do
        let(:user) { create(:user) }

        it { is_expected.to be_empty }
      end
    end

    context 'with search filter' do
      let(:params) { { search: search_term } }

      context 'when search matches db dashboard only' do
        let(:search_term) { 'Sales' }

        it { is_expected.to include(db_dashboard) }

        it { is_expected.not_to include(system_dashboard) }
      end

      context 'when search matches system dashboard only' do
        let(:search_term) { 'GitLab' }

        it { is_expected.to include(system_dashboard) }

        it { is_expected.not_to include(db_dashboard) }
      end

      context 'when search matches both' do
        let(:search_term) { 'Dashboard' }

        let(:system_dashboard) do
          Analytics::CustomDashboards::SystemDashboard.new(
            slug: 'sales_dashboard',
            config: { 'title' => 'Sales Dashboard' }
          )
        end

        it { is_expected.to include(db_dashboard, system_dashboard) }
      end

      context 'when search matches nothing' do
        let(:search_term) { 'Nonexistent' }

        it { is_expected.to be_empty }
      end

      context 'when search is case insensitive for system dashboards' do
        let(:search_term) { 'gitlab' }

        it { is_expected.to include(system_dashboard) }
      end
    end

    context 'when there are no system dashboards' do
      before do
        allow(Analytics::CustomDashboards::SystemDashboardsLoader).to receive(:all).and_return([])
      end

      it { is_expected.to contain_exactly(db_dashboard) }
    end

    context 'when there are no db dashboards' do
      let(:organization) { create(:organization) }

      before do
        Organizations::OrganizationUser.find_or_create_by!(organization: organization, user: user)
      end

      it { is_expected.to contain_exactly(system_dashboard) }
    end

    context 'when organization has more than MAX_DB_DASHBOARDS dashboards' do
      before do
        stub_const('Analytics::CustomDashboards::DashboardsLoaderService::MAX_DB_DASHBOARDS', 2)
        create_list(:dashboard, 3, organization: organization, namespace: nil)
      end

      it 'limits db dashboards to MAX_DB_DASHBOARDS' do
        db_results = result.select { |d| d.is_a?(Analytics::CustomDashboards::Dashboard) }
        expect(db_results.size).to eq(2)
      end
    end

    context 'with gitlab scope filter' do
      let(:params) { { scope: :gitlab } }

      it { is_expected.to contain_exactly(system_dashboard) }

      it { is_expected.not_to include(db_dashboard) }

      context 'with search filter matching system dashboard' do
        let(:params) { { scope: :gitlab, search: 'GitLab' } }

        it { is_expected.to include(system_dashboard) }

        it { is_expected.not_to include(db_dashboard) }
      end

      context 'when search does not match any system dashboard' do
        let(:params) { { scope: :gitlab, search: 'Nonexistent' } }

        it { is_expected.to be_empty }
      end
    end

    context 'with user scope filter' do
      let(:params) { { scope: :user } }

      it { is_expected.to include(db_dashboard) }

      it { is_expected.not_to include(system_dashboard) }
    end
  end
end
