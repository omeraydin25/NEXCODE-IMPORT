# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::DailyBuildGroupReportResultsFinder, feature_category: :continuous_integration do
  describe '#execute' do
    let_it_be(:current_user) { create(:user) }
    let_it_be(:group) { create(:group, :private) }
    let_it_be(:rspec_project) { create(:project, namespace: group) }
    let_it_be(:rspec_coverage) { create_daily_coverage('rspec', 95.0, '2020-03-10', rspec_project, group) }
    let_it_be(:karma_project) { create(:project, namespace: group) }
    let_it_be(:karma_coverage) { create_daily_coverage('karma', 89.0, '2020-03-09', karma_project, group) }
    let_it_be(:generic_project) { create(:project) }
    let_it_be(:generic_coverage) { create_daily_coverage('unreported', 95.0, '2020-03-10', generic_project) }

    let(:ref_path) { 'refs/heads/master' }
    let(:start_date) { '2020-03-09' }
    let(:end_date) { '2020-03-10' }
    let(:limit) { nil }
    let(:sort) { false }
    let(:group_activity) { nil }

    let(:params) do
      {
        group: group,
        coverage: true,
        ref_path: ref_path,
        start_date: start_date,
        end_date: end_date,
        sort: sort,
        limit: limit,
        group_activity: group_activity
      }
    end

    let(:finder) { described_class.new(params: params, current_user: current_user) }

    subject(:coverages) { finder.execute }

    context 'with permissions' do
      before_all do
        group.add_reporter(current_user)
      end

      context 'when sort is true' do
        let(:sort) { true }

        it 'returns coverages belonging to the group' do
          expect(coverages).to contain_exactly(rspec_coverage, karma_coverage)
        end
      end

      context 'with a limit below 1000' do
        let(:limit) { 5 }

        it 'uses the provided limit' do
          expect(coverages.limit_value).to eq(5)
        end
      end

      context 'with a limit above 1000' do
        let(:limit) { 1001 }

        it 'returns MAX_ITEMS as a limit' do
          expect(coverages.limit_value).to eq(Ci::DailyBuildGroupReportResultsFinder::MAX_ITEMS)
        end
      end

      context 'without a limit' do
        it 'returns MAX_ITEMS as a limit' do
          expect(coverages.limit_value).to eq(Ci::DailyBuildGroupReportResultsFinder::MAX_ITEMS)
        end
      end

      context 'with group_activity' do
        let(:group_activity) { true }

        let_it_be(:karma_coverage_2) { create_daily_coverage('karma', 89.0, '2020-03-10', karma_project, group) }

        it 'returns the group activity aggregated data' do
          expected_results = [
            {
              average_coverage: 89.0,
              coverage_count: 1,
              project_count: 1,
              date: '2020-03-09'.to_date
            },
            {
              average_coverage: 92.0,
              coverage_count: 2,
              project_count: 2,
              date: '2020-03-10'.to_date
            }
          ]

          expect(coverages).to eq(expected_results)
        end
      end

      context 'when the group has inactive projects' do
        let_it_be(:archived_project) { create(:project, :archived, namespace: group) }
        let_it_be(:pending_delete_project) { create(:project, pending_delete: true, namespace: group) }
        let_it_be(:marked_for_deletion_project) { create(:project, :aimed_for_deletion, namespace: group) }

        before_all do
          [archived_project, pending_delete_project, marked_for_deletion_project].each do |project|
            create_daily_coverage('rspec', 50.0, '2020-03-10', project, group)
          end
        end

        it 'excludes coverages from archived and deleted projects' do
          expect(coverages).to contain_exactly(rspec_coverage, karma_coverage)
        end

        context 'with group_activity' do
          let(:group_activity) { true }

          it 'excludes inactive projects from the aggregated data' do
            expect(coverages).to eq([
              { average_coverage: 89.0, coverage_count: 1, project_count: 1, date: '2020-03-09'.to_date },
              { average_coverage: 95.0, coverage_count: 1, project_count: 1, date: '2020-03-10'.to_date }
            ])
          end
        end
      end

      context 'when the group is archived' do
        let_it_be(:archived_group) { create(:group, :private, :archived) }
        let_it_be(:project_in_archived_group) { create(:project, namespace: archived_group) }
        let_it_be(:archived_group_coverage) do
          create_daily_coverage('rspec', 95.0, '2020-03-10', project_in_archived_group, archived_group)
        end

        let(:params) { super().merge(group: archived_group) }

        before_all do
          archived_group.add_reporter(current_user)
        end

        it 'excludes coverages from projects in the archived group' do
          expect(coverages).to be_empty
        end

        it 'does not query projects for inactive IDs' do
          expect(::Project).not_to receive(:in_namespace)

          coverages
        end
      end

      context 'when an ancestor group is archived' do
        let_it_be(:archived_parent) { create(:group, :private, :archived) }
        let_it_be(:subgroup) { create(:group, :private, parent: archived_parent) }
        let_it_be(:project_in_subgroup) { create(:project, namespace: subgroup) }
        let_it_be(:subgroup_coverage) do
          create_daily_coverage('rspec', 95.0, '2020-03-10', project_in_subgroup, subgroup)
        end

        let(:params) { super().merge(group: subgroup) }

        before_all do
          subgroup.add_reporter(current_user)
        end

        it 'returns no coverages' do
          expect(coverages).to be_empty
        end
      end

      context 'when the group is scheduled for deletion' do
        let_it_be(:scheduled_group, reload: true) { create(:group, :private, :deletion_scheduled) }
        let_it_be(:project_in_scheduled_group) { create(:project, namespace: scheduled_group) }
        let_it_be(:scheduled_group_coverage) do
          create_daily_coverage('rspec', 95.0, '2020-03-10', project_in_scheduled_group, scheduled_group)
        end

        let(:params) { super().merge(group: scheduled_group) }

        before_all do
          scheduled_group.add_reporter(current_user)
        end

        it 'returns no coverages' do
          expect(coverages).to be_empty
        end

        it 'does not query projects for inactive IDs' do
          expect(::Project).not_to receive(:in_namespace)

          coverages
        end
      end

      context 'when the group has no inactive projects' do
        it 'does not filter by project ID' do
          expect(coverages.to_sql).not_to include('project_id')
        end
      end
    end

    context 'without permmissions' do
      it 'returns an empty result' do
        expect(coverages).to be_empty
      end
    end
  end

  private

  def create_daily_coverage(group_name, coverage, date, project, group = nil)
    create(
      :ci_daily_build_group_report_result,
      project: project,
      ref_path: 'refs/heads/master',
      group_name: group_name,
      data: { 'coverage' => coverage },
      date: date,
      group: group
    )
  end
end
