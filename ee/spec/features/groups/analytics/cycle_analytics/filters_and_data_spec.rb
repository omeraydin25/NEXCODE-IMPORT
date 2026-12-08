# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Group value stream analytics filters and data', :js, feature_category: :value_stream_management do
  include CycleAnalyticsHelpers
  include ListboxHelpers

  group_label1_title = 'Jordan'
  group_label2_title = 'Pippen'
  milestone_title = 'beta'
  username = 'joebloggs'
  let_it_be(:group, freeze: false) { create(:group) }
  let_it_be(:user, freeze: false) { create(:user, username: username) }
  let_it_be(:project, freeze: false) { create(:project, :repository, namespace: group, name: 'Cool fun project') }
  let_it_be(:sub_group_project, freeze: false) { create(:project, :repository, namespace: group, name: 'Cool sub group project') }
  let_it_be(:group_label1, freeze: false) { create(:group_label, title: group_label1_title, group: group) }
  let_it_be(:group_label2, freeze: false) { create(:group_label, title: group_label2_title, group: group) }
  let_it_be(:custom_value_stream_name) { "First custom value stream" }
  let_it_be(:predefined_date_ranges_dropdown_selector) { '[data-testid="vsa-predefined-date-ranges-dropdown"]' }

  let(:milestone) { create(:milestone, title: milestone_title, project: project) }
  let(:mr) { create_merge_request_closing_issue(user, project, issue, commit_message: "References #{issue.to_reference}") }
  let(:pipeline) { create(:ci_pipeline, status: 'created', project: project, ref: mr.source_branch, sha: mr.source_branch_sha, head_pipeline_of: mr) }

  let(:path_nav_selector) { '[data-testid="vsa-path-navigation"]' }
  let(:card_metric_selector) { '[data-testid="vsa-metrics"] .gl-single-stat' }

  3.times do |i|
    let_it_be(:"issue_#{i}") { create(:issue, title: "New Issue #{i}", project: sub_group_project, created_at: 2.days.ago) }
  end

  def select_stage(name)
    string_id = "CycleAnalyticsStage|#{name}"
    within_testid('vsa-path-navigation') do
      page.find('li', text: s_(string_id), match: :prefer_exact).click
    end

    wait_for_requests
  end

  def select_predefined_date_range(label)
    page.within(predefined_date_ranges_dropdown_selector) do
      toggle_custom_toggle_listbox('[data-testid="selected-date-range"]')
      select_listbox_item(label, exact_text: true)
    end

    wait_for_requests
  end

  def toggle_custom_toggle_listbox(toggle_selector)
    send_keys :escape # Dismiss tooltip so it doesn't cover listbox
    find(toggle_selector).click
  end

  before do
    stub_licensed_features(cycle_analytics_for_groups: true, type_of_work_analytics: true, dora4_analytics: true, group_level_analytics_dashboard: true)

    group.add_owner(user)
    project.add_maintainer(user)

    sign_in(user)
  end

  # The empty state, the filters, the path navigation, the dashboard link and the overview stage
  # are covered by ee/spec/frontend/integration/value_stream_analytics/filters_and_data_spec.js
  context 'with value streams' do
    def vsa_stages(selected_group)
      [
        create(:cycle_analytics_stage, namespace: selected_group, name: "Issue", relative_position: 1, start_event_identifier: :issue_created, end_event_identifier: :issue_closed),
        create(:cycle_analytics_stage, namespace: selected_group, name: "Code", relative_position: 2, start_event_identifier: :merge_request_created, end_event_identifier: :merge_request_merged),
        create(:cycle_analytics_stage, namespace: selected_group, name: "Milestone Plan", relative_position: 3, start_event_identifier: :issue_first_associated_with_milestone, end_event_identifier: :issue_first_added_to_board)
      ]
    end

    let(:issue) { create(:issue, project: project) }

    let_it_be(:value_stream) { create(:cycle_analytics_value_stream, namespace: group, name: custom_value_stream_name, stages: vsa_stages(group)) }

    context 'with a group' do
      before do
        select_group_and_custom_value_stream(group, custom_value_stream_name)
        wait_for_requests
      end

      it 'displays lifecycle metrics', :aggregate_failures do
        expect(vsa_metrics_titles.length).to eq 4

        lead_time = page.all(card_metric_selector).first

        expect(lead_time).to have_content(_('Lead time'))
        expect(lead_time).to have_content('-')

        cycle_time = page.all(card_metric_selector)[1]

        expect(cycle_time).to have_content(_('Cycle time'))
        expect(cycle_time).to have_content('-')

        issue_count = page.all(card_metric_selector)[2]
        expect(issue_count).to have_content(n_('New issue', 'New issues', 4))

        deploys_count = page.all(card_metric_selector)[3]

        expect(deploys_count).to have_content(n_('Deploy', 'Deploys', 0))
        expect(deploys_count).to have_content('-')
      end
    end
  end

  context 'with a predefined date range', :js, time_travel_to: '2024-07-11' do
    using RSpec::Parameterized::TableSyntax

    # add an additional date outside of the predefined start dates for testing purposes
    start_event_dates = [1.week.ago, 30.days.ago, 90.days.ago, 180.days.ago, 200.days.ago]

    start_event_dates.each_with_index do |date, i|
      let_it_be(:"issue_#{i}") do
        create(:issue, title: "New Issue #{i}", project: project).tap do |issue|
          issue.update!(created_at: date.middle_of_day)
          issue.metrics.update!(first_associated_with_milestone_at: date + 5.days)
        end
      end
    end

    let_it_be(:value_stream) { create(:cycle_analytics_value_stream, namespace: group) }

    where(:predefined_date_range, :expected_events_count) do
      _('Last week')     | 1
      _('Last 30 days')  | 2
      _('Last 90 days')  | 3
      _('Last 180 days') | 4
    end

    with_them do
      before do
        Gitlab::Analytics::CycleAnalytics::DefaultStages.all.map do |params|
          group.cycle_analytics_stages.create!(params.merge(value_stream: value_stream))
        end

        create_value_stream_aggregation(group)

        select_group(group)
        select_stage('Issue')
        select_predefined_date_range(predefined_date_range)
      end

      context 'for the stage table' do
        it 'displays the correct number of events when a predefined date range is selected' do
          expect(page).to have_css('[data-testid="vsa-stage-table"]')
          expect(page.all('[data-testid="vsa-stage-event"]').length).to eq(expected_events_count)
        end
      end
    end
  end

  context 'with lots of data', :js, :sidekiq_inline do
    let(:issue) { create(:issue, project: project) }

    around do |example|
      freeze_time { example.run }
    end

    before do
      issue.update!(created_at: 5.days.ago.middle_of_day)
      mr.update!(created_at: issue.created_at + 1.day)
      create_cycle(user, project, issue, mr, milestone, pipeline)
      create(:labeled_issue, created_at: issue.created_at, project: create(:project, group: group), labels: [group_label1], assignees: [user])
      create(:labeled_issue, created_at: issue.created_at + 1.day, project: create(:project, group: group), labels: [group_label1], assignees: [user])
      create(:labeled_issue, created_at: issue.created_at + 2.days, project: create(:project, group: group), labels: [group_label2])

      issue.metrics.update!(first_mentioned_in_commit_at: mr.created_at - 5.hours, first_associated_with_milestone_at: issue.created_at + 2.days)
      mr.metrics.update!(first_deployed_to_production_at: mr.created_at + 2.hours, merged_at: mr.created_at + 1.hour)

      deploy_master(user, project, environment: 'staging')
      deploy_master(user, project)

      value_stream = create(:cycle_analytics_value_stream, namespace: group)
      Gitlab::Analytics::CycleAnalytics::DefaultStages.all.map do |params|
        group.cycle_analytics_stages.build(params.merge(value_stream: value_stream)).save!
      end
      create_value_stream_aggregation(group)

      select_group(group)
    end

    stages_with_data = [
      { title: 'Issue', description: 'Time before an issue gets scheduled', events_count: 1, time: '2 days' },
      { title: 'Code', description: 'Time until first merge request', events_count: 1, time: '5 hours' },
      { title: 'Review', description: 'Time between merge request creation and merge/close', events_count: 1, time: '1 hour' },
      { title: 'Staging', description: 'From merge request merge until deploy to production', events_count: 1, time: '1 hour' }
    ]

    stages_without_data = [
      { title: 'Plan', description: 'Time before an issue starts implementation', events_count: 0, time: "-" },
      { title: 'Test', description: 'Total test time for all commits/merges', events_count: 0, time: "-" }
    ]

    it 'each stage with events will display the stage events list when selected' do
      stages_without_data.each do |stage|
        select_stage(stage[:title])
        expect(page).not_to have_css('[data-testid="vsa-stage-event"]')
      end

      stages_with_data.each do |stage|
        select_stage(stage[:title])
        expect(page).to have_css('[data-testid="vsa-stage-table"]')
        expect(page.all('[data-testid="vsa-stage-event"]').length).to eq(stage[:events_count])
      end
    end

    it 'each stage will be selectable' do
      [].concat(stages_without_data, stages_with_data).each do |stage|
        select_stage(stage[:title])

        stage_name = page.find("#{path_nav_selector} .gl-path-active-item").text
        expect(stage_name).to include(stage[:title])
        expect(stage_name).to include(stage[:time])

        expect(page).to have_css('[data-testid="vsa-duration-chart"]')
        expect(page).not_to have_css('[data-testid="vsa-duration-overview-chart"]')
      end
    end

    it 'has data available' do
      duration_overview_chart = find_by_testid('vsa-duration-overview-chart')
      expect(duration_overview_chart).not_to have_text(_("There is no data available. Please change your selection."))
      expect(duration_overview_chart).to have_text(s_('CycleAnalytics|Average time to completion'))

      tasks_by_type_chart_content = page.find('.js-tasks-by-type-chart')
      expect(tasks_by_type_chart_content).not_to have_text(_("There is no data available. Please change your selection."))
    end

    context 'with filters applied' do
      before do
        visit group_analytics_cycle_analytics_path(group, created_before: 340.days.ago.to_date, created_after: 400.days.ago.to_date)

        wait_for_stages_to_load
      end

      it 'filters the data' do
        duration_overview_chart = find_by_testid('vsa-duration-overview-chart')
        expect(duration_overview_chart).not_to have_text(s_('CycleAnalytics|Average time to completion (days)'))
        expect(duration_overview_chart).to have_text(
          _('No data available ' \
            'Try adjusting the filters, or creating an issue or merge request to collect more data')
        )

        tasks_by_type_chart_content = page.find('.js-tasks-by-type-chart')
        expect(tasks_by_type_chart_content).to have_text(
          _('No data available ' \
            'Try adjusting the filters, or creating an issue or merge request to collect more data')
        )
      end
    end

    # One example for all filters, so the slow `with lots of data` setup runs once, not once per filter.
    it 'filters lifecycle metrics', :aggregate_failures do
      [
        ['fake_filter_that_doesnt_work', 'fake-filter', 7, 1],
        ['project_ids[]', project.id, 1, 1],
        ['label_name[]', group_label1_title, 2, 1],
        ['label_name[]', group_label2_title, 1, 1],
        ['milestone_title', milestone_title, 1, 1],
        ['assignee_username[]', username, 2, 1],
        ['author_username', username, "-", 1]
      ].each do |filter, value, new_issues_value, deploys_value|
        row = "#{filter}=#{value}"

        aggregate_failures(row) do
          visit "#{group_analytics_cycle_analytics_path(group)}?#{row}"
          wait_for_stages_to_load

          issue_count = page.all(card_metric_selector)[2]
          expect(issue_count).to have_content(n_('New issue', 'New issues', new_issues_value))
          expect(issue_count).to have_content(new_issues_value)

          deploys_count = page.all(card_metric_selector)[3]
          expect(deploys_count).to have_content(deploys_value)
        end
      end
    end
  end
end
