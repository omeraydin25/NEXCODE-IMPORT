# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Value stream analytics Integration (JavaScript fixtures)', type: :request,
  feature_category: :value_stream_management do
  include CycleAnalyticsHelpers
  include GraphqlHelpers
  include JavaScriptFixturesHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:group, freeze: false) { create(:group, name: 'VSA group', path: 'vsa-group') }
  let_it_be(:sub_group, freeze: false) { create(:group, name: 'VSA sub group', path: 'vsa-sub-group', parent: group) }
  let_it_be(:empty_group, freeze: false) { create(:group, name: 'VSA empty group', path: 'vsa-empty-group') }
  let_it_be(:project, freeze: false) { create(:project, namespace: group, name: 'Cool fun project') }

  let_it_be(:value_stream) do
    create(:cycle_analytics_value_stream, namespace: group, name: 'First custom value stream')
  end

  let_it_be(:subgroup_value_stream) do
    create(:cycle_analytics_value_stream, namespace: sub_group, name: 'First subgroup value stream')
  end

  base_output_path = 'analytics/value_stream_analytics/integration/'

  def create_stages(stream, last_stage_name)
    attrs = { namespace: stream.namespace, value_stream: stream }

    create(:cycle_analytics_stage, name: 'Issue', relative_position: 1, start_event_identifier: :issue_created,
      end_event_identifier: :issue_closed, **attrs)
    create(:cycle_analytics_stage, name: 'Code', relative_position: 2, start_event_identifier: :merge_request_created,
      end_event_identifier: :merge_request_merged, **attrs)
    create(:cycle_analytics_stage, name: last_stage_name, relative_position: 3,
      start_event_identifier: :issue_first_associated_with_milestone,
      end_event_identifier: :issue_first_added_to_board, **attrs)
  end

  before_all do
    group.add_owner(user)
    empty_group.add_owner(user)
    create_stages(value_stream, 'Milestone Plan')
    create_stages(subgroup_value_stream, 'Sub group plan')
  end

  # The page computes its default date range when its module loads, from Jest's fake date.
  around do |example|
    travel_to(Time.utc(2020, 7, 6, 10)) { example.run }
  end

  before do
    stub_licensed_features(cycle_analytics_for_groups: true, type_of_work_analytics: true, dora4_analytics: true,
      group_level_analytics_dashboard: true)
    create_value_stream_aggregation(group)
    sign_in(user)
  end

  def date_params
    { created_after: 30.days.ago.to_date.iso8601, created_before: Date.current.iso8601 }
  end

  def stages_params
    { start_date: 30.days.ago.to_date.iso8601 }
  end

  def dataset
    Nokogiri::HTML(response.body).at_css('#js-cycle-analytics')
  end

  describe 'pages' do
    it "#{base_output_path}group_page.html" do
      get group_analytics_cycle_analytics_path(group)

      expect(response).to have_gitlab_http_status(:ok)
      expect(dataset['data-enable-projects-filter']).to eq('true')
      expect(dataset['data-enable-vsd-link']).to eq('true')
      expect(dataset['data-aggregation-last-run-at']).to be_present
    end

    it "#{base_output_path}sub_group_page.html" do
      get group_analytics_cycle_analytics_path(sub_group)

      expect(response).to have_gitlab_http_status(:ok)
      expect(dataset['data-namespace-rest-api-request-path']).to eq("groups/#{sub_group.full_path}")
      expect(dataset['data-enable-vsd-link']).to eq('true')
      expect(dataset['data-aggregation-last-run-at']).to be_present
    end

    it "#{base_output_path}group_page_without_aggregation.html" do
      Analytics::CycleAnalytics::Aggregation.find_by(namespace: group).destroy!

      get group_analytics_cycle_analytics_path(group)

      expect(response).to have_gitlab_http_status(:ok)
      expect(dataset['data-aggregation-enabled']).to eq('true')
      expect(dataset['data-aggregation-last-run-at']).to be_blank
    end

    it "#{base_output_path}empty_group_page.html" do
      get group_analytics_cycle_analytics_path(empty_group)

      expect(response).to have_gitlab_http_status(:ok)
    end

    it "#{base_output_path}group_page_with_project.html" do
      get group_analytics_cycle_analytics_path(group, project_ids: [project.id])

      expect(response).to have_gitlab_http_status(:ok)
      expect(dataset['data-projects']).to include(project.name)
    end

    it "#{base_output_path}group_page_with_custom_dates.html" do
      get group_analytics_cycle_analytics_path(group, created_after: 60.days.ago.to_date.iso8601,
        created_before: 10.days.ago.to_date.iso8601)

      expect(response).to have_gitlab_http_status(:ok)
      expect(dataset['data-created-after']).to eq(60.days.ago.to_date.iso8601)
      expect(dataset['data-created-before']).to eq(10.days.ago.to_date.iso8601)
    end

    it "#{base_output_path}group_page_with_invalid_dates.html" do
      get group_analytics_cycle_analytics_path(group, created_after: 10.days.ago.to_date.iso8601,
        created_before: 60.days.ago.to_date.iso8601)

      expect(response).to have_gitlab_http_status(:ok)
      expect(dataset['data-created-after']).to be_nil
    end
  end

  describe 'REST' do
    it "#{base_output_path}value_streams.json" do
      get group_analytics_cycle_analytics_value_streams_path(group, format: :json)

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response.pluck('name')).to eq(['First custom value stream'])
    end

    it "#{base_output_path}sub_group_value_streams.json" do
      get group_analytics_cycle_analytics_value_streams_path(sub_group, format: :json)

      expect(json_response.pluck('name')).to eq(['First subgroup value stream'])
    end

    it "#{base_output_path}empty_group_value_streams.json" do
      get group_analytics_cycle_analytics_value_streams_path(empty_group, format: :json)

      expect(json_response).to be_empty
    end

    it "#{base_output_path}stages.json" do
      get group_analytics_cycle_analytics_value_stream_stages_path(group, value_stream, format: :json),
        params: stages_params

      expect(json_response['stages'].pluck('title')).to eq(['Issue', 'Code', 'Milestone Plan'])
    end

    it "#{base_output_path}sub_group_stages.json" do
      get group_analytics_cycle_analytics_value_stream_stages_path(sub_group, subgroup_value_stream, format: :json),
        params: stages_params

      expect(json_response['stages'].pluck('title')).to eq(['Issue', 'Code', 'Sub group plan'])
    end

    it "#{base_output_path}empty_group_stages.json" do
      get group_analytics_cycle_analytics_value_stream_stages_path(empty_group, 'default', format: :json),
        params: stages_params

      expect(json_response['stages']).not_to be_empty
    end

    it "#{base_output_path}stage_median.json" do
      get median_group_analytics_cycle_analytics_value_stream_stage_path(group, value_stream,
        value_stream.stages.first, format: :json), params: date_params

      expect(json_response['value']).to be_nil
    end

    it "#{base_output_path}stage_count.json" do
      get count_group_analytics_cycle_analytics_value_stream_stage_path(group, value_stream,
        value_stream.stages.first, format: :json), params: date_params

      expect(json_response['count']).to eq(0)
    end

    it "#{base_output_path}stage_records.json" do
      get records_group_analytics_cycle_analytics_value_stream_stage_path(group, value_stream,
        value_stream.stages.first, format: :json), params: date_params

      expect(json_response).to be_empty
    end

    context 'with a closed issue' do
      before do
        create(:issue, :closed, project: project, created_at: 3.days.ago, closed_at: 1.day.ago)
        Analytics::CycleAnalytics::NamespaceAggregatorService.new(
          aggregation: Analytics::CycleAnalytics::Aggregation.find_by(namespace: group), mode: :full
        ).execute
      end

      it "#{base_output_path}stage_records_with_event.json" do
        get records_group_analytics_cycle_analytics_value_stream_stage_path(group, value_stream,
          value_stream.stages.first, format: :json), params: date_params

        expect(json_response.size).to eq(1)
      end
    end

    it "#{base_output_path}top_labels.json" do
      get top_labels_group_analytics_tasks_by_type_path(group, format: :json),
        params: date_params.merge(subject: 'Issue')

      expect(json_response).to be_empty
    end
  end

  describe GraphQL::Query do
    let(:average_durations_query) do
      get_graphql_query_as_string(
        'analytics/cycle_analytics/graphql/queries/get_value_stream_stage_average_durations.query.graphql',
        ee: true)
    end

    def post_average_durations(namespace, stream, index)
      post_graphql(average_durations_query, current_user: user, variables: {
        fullPath: namespace.full_path,
        valueStreamId: stream.to_global_id.to_s,
        stageId: stream.stages.order(:relative_position)[index].to_global_id.to_s,
        startDate: 30.days.ago.to_date.iso8601,
        endDate: Date.current.iso8601
      })
    end

    def post_tasks_by_type_labels(namespace)
      query = get_graphql_query_as_string(
        'analytics/cycle_analytics/graphql/queries/get_tasks_by_type_labels.query.graphql', ee: true)

      post_graphql(query, current_user: user, variables: { fullPath: namespace.full_path, searchTerm: '' })
    end

    def post_flow_metrics(namespace)
      query = get_graphql_query_as_string('analytics/shared/graphql/flow_metrics.query.graphql')

      post_graphql(query, current_user: user, variables: {
        fullPath: namespace.full_path,
        startDate: 30.days.ago.to_date.iso8601,
        endDate: Date.current.iso8601
      })
    end

    def post_group_projects(namespace)
      query = get_graphql_query_as_string('analytics/shared/graphql/projects.query.graphql')

      post_graphql(query, current_user: user, variables: {
        groupFullPath: namespace.full_path,
        search: '',
        first: 50,
        includeSubgroups: true
      })
    end

    { '' => :value_stream, '_sub_group' => :subgroup_value_stream }.each do |suffix, stream_name|
      3.times do |index|
        it "#{base_output_path}get_value_stream_stage_average_durations#{suffix}_#{index}.query.graphql.json" do
          stream = public_send(stream_name)
          post_average_durations(stream.namespace, stream, index)

          expect_graphql_errors_to_be_empty
          expect(graphql_data_at(:group, :value_streams, :nodes, 0, :stages, 0, :metrics, :series,
            :average_durations)).to be_empty
        end
      end
    end

    { '' => :group, '_sub_group' => :sub_group }.each do |suffix, namespace_name|
      it "#{base_output_path}get_tasks_by_type_labels#{suffix}.query.graphql.json" do
        post_tasks_by_type_labels(public_send(namespace_name))

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:group, :labels, :nodes)).to be_empty
      end

      it "#{base_output_path}flow_metrics_query#{suffix}.query.graphql.json" do
        post_flow_metrics(public_send(namespace_name))

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:group, :flow_metrics, :issues, :value)).to eq(0)
      end
    end

    it "#{base_output_path}analytics_get_group_projects.query.graphql.json" do
      post_group_projects(group)

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:group, :projects, :nodes, :name)).to eq([project.name])
    end

    it "#{base_output_path}analytics_get_group_projects_sub_group.query.graphql.json" do
      post_group_projects(sub_group)

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:group, :projects, :nodes)).to be_empty
    end
  end
end
