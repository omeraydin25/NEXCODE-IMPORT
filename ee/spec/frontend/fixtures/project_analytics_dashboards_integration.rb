# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Project analytics dashboards Integration (JavaScript fixtures)', type: :request,
  feature_category: :value_stream_management do
  include GraphqlHelpers
  include JavaScriptFixturesHelpers
  include ValueStreamsDashboardHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, name: 'vsd test group', path: 'vsd-test-group') }
  let_it_be(:project) { create(:project, :repository, name: 'vsd project', path: 'vsd-project', namespace: group) }

  let(:responses_fixture) { {} }

  base_output_path = 'analytics/project_analytics_dashboards/integration/'

  before_all do
    group.add_developer(user)
    project.add_developer(user)
  end

  # Records on the day Jest fakes, so the records fall inside the ranges the page shows.
  around do |example|
    travel_to(Time.utc(2020, 7, 6)) { example.run }
  end

  before do
    stub_licensed_features(
      project_level_analytics_dashboard: true,
      dora4_analytics: true, security_dashboard: true, cycle_analytics_for_projects: true,
      group_level_analytics_dashboard: true, cycle_analytics_for_groups: true
    )
  end

  def response
    # The fixture helper stores `response` after the example; a responses fixture is the whole list.
    responses_fixture[:body] || super
  end

  def dataset
    Nokogiri::HTML(response.body).at_css('#js-analytics-dashboards-list-app')
  end

  def query_string(path, ee: true)
    get_graphql_query_as_string(path, ee: ee)
  end

  def post_query(query, variables, as: user)
    post_graphql(query, current_user: as, variables: variables)

    expect_graphql_errors_to_be_empty
  end

  def record_responses(query, variable_sets, as: user)
    entries = variable_sets.map do |variables|
      post_query(query, variables, as: as)

      { variables: variables, response: json_response }
    end

    responses_fixture[:body] = Gitlab::Json.dump(entries)

    entries.map { |entry| entry[:response] }
  end

  describe 'pages' do
    before do
      sign_in(user)
    end

    it "#{base_output_path}project_dashboards_page.html" do
      get project_analytics_dashboards_path(project)

      expect(response).to have_gitlab_http_status(:ok)
      expect(dataset['data-namespace-full-path']).to eq(project.full_path)
      expect(dataset['data-overview-counts-aggregation-enabled']).to eq('false')

      # The controller pushes these through `gon`, which the recorded page leaves out.
      expect(%i[read_dora4_analytics read_cycle_analytics read_security_resource]
        .map { |ability| Ability.allowed?(user, ability, project) }).to all(be(true))
      expect(%i[dora4_analytics security_dashboard]
        .map { |feature| project.licensed_feature_available?(feature) }).to all(be(true))
    end

    it "#{base_output_path}project_dashboards_page_with_aggregation.html" do
      create(:value_stream_dashboard_aggregation, namespace: group, enabled: true)

      get project_analytics_dashboards_path(project)

      expect(response).to have_gitlab_http_status(:ok)
      expect(dataset['data-overview-counts-aggregation-enabled']).to eq('true')
    end
  end

  describe GraphQL::Query, type: :request do
    let(:dashboards_path) { 'analytics/analytics_dashboards/graphql/queries/' }

    it "#{base_output_path}get_all_cusomizable_dashboards.query.graphql.json" do
      post_query(query_string("#{dashboards_path}get_all_customizable_dashboards.query.graphql"),
        { fullPath: project.full_path })

      slugs = graphql_data_at(:project, :customizable_dashboards, :nodes).pluck('slug')
      expect(slugs.first).to eq('value_streams_dashboard')
      expect(slugs).to include('dora_metrics', 'merge_request_analytics')
    end

    %w[value_streams_dashboard dora_metrics merge_request_analytics].each do |slug|
      it "#{base_output_path}get_customizable_dashboard_#{slug}.query.graphql.json" do
        post_query(query_string("#{dashboards_path}get_customizable_dashboard.query.graphql"),
          { fullPath: project.full_path, slug: slug })

        expect(graphql_data_at(:project, :customizable_dashboards, :nodes, 0, :slug)).to eq(slug)
      end
    end

    it "#{base_output_path}get_group_or_project.query.graphql.json" do
      post_query(query_string('explore/analytics_dashboards/metrics/graphql/get_group_or_project.query.graphql',
        ee: false), { fullPath: project.full_path })

      expect(graphql_data_at(:project, :name)).to eq(project.name)
    end

    it "#{base_output_path}get_group_or_project_ee.query.graphql.json" do
      post_query(query_string('explore/analytics_dashboards/metrics/graphql/get_group_or_project.query.graphql'),
        { fullPath: project.full_path })

      expect(graphql_data_at(:project, :user_permissions)).to include(
        'readDora4Analytics' => true, 'readCycleAnalytics' => true, 'readSecurityResource' => true
      )
    end

    describe 'usage overview' do
      let(:query) { query_string('explore/analytics_dashboards/graphql/get_usage_overview.query.graphql') }
      let(:metrics) { %w[Issues MergeRequests Pipelines] }
      let(:include_keys) { %w[Groups Projects Users Issues MergeRequests Pipelines] }

      let(:variable_sets) do
        metrics.map do |metric|
          include_keys
            .to_h { |key| [:"include#{key}", key == metric] }
            .merge(fullPath: project.full_path, startDate: '2019-07-06', endDate: '2020-07-06')
        end
      end

      def counts
        record_responses(query, variable_sets).map do |result|
          result.dig('data', 'project').slice('issues', 'merge_requests', 'pipelines').each_value.first&.dig('count')
        end
      end

      it "#{base_output_path}usage_overview_without_data.json" do
        expect(counts).to eq([nil, nil, nil])
      end

      it "#{base_output_path}usage_overview_with_data.json" do
        create_mock_usage_overview_metrics(project)

        expect(counts).to eq([1500, 1000, 2000])
      end
    end

    it "#{base_output_path}dora_metrics_responses.json" do
      query = query_string('analytics/shared/graphql/dora_metrics.query.graphql', ee: false)
      variable_sets = %w[ALL DAILY].map do |interval|
        { skipDeploymentFrequency: false, skipLeadTimeForChanges: false, skipTimeToRestoreService: false,
          skipChangeFailureRate: false, fullPath: project.full_path, interval: interval,
          startDate: '2020-01-08T00:00:00.000Z', endDate: '2020-07-06T00:00:00.000Z' }
      end

      results = record_responses(query, variable_sets)

      expect(results.map { |result| result.dig('data', 'project', 'dora', 'metrics') }).to all(be_present)
    end

    it "#{base_output_path}flow_metrics_responses.json" do
      results = record_responses(query_string('analytics/shared/graphql/flow_metrics.query.graphql', ee: false), [{
        skipIssueCount: false, skipIssuesCompletedCount: false, skipCycleTime: false, skipLeadTime: false,
        skipDeploymentCount: false, skipTimeToMerge: false, fullPath: project.full_path,
        startDate: '2020-07-01T00:00:00.000Z', endDate: '2020-07-06T00:00:00.000Z'
      }])

      expect(results.first.dig('data', 'project', 'flowMetrics')).to be_present
    end

    it "#{base_output_path}merge_requests_responses.json" do
      results = record_responses(
        query_string('explore/analytics_dashboards/metrics/graphql/merge_requests.query.graphql', ee: false),
        [{ fullPath: project.full_path, startDate: '2020-07-01', endDate: '2020-07-06', state: 'merged' }]
      )

      expect(results.first.dig('data', 'project', 'mergeRequests')).to be_present
    end

    it "#{base_output_path}vulnerabilities_responses.json" do
      results = record_responses(
        query_string('explore/analytics_dashboards/metrics/graphql/vulnerabilities.query.graphql', ee: true),
        [{ skipCritical: false, skipHigh: false, fullPath: project.full_path, startDate: '2020-07-06',
           endDate: '2020-07-06' }]
      )

      expect(results.first.dig('data', 'project')).to be_present
    end

    describe 'merge request analytics' do
      let(:filters) do
        { fullPath: project.full_path, labels: nil, notLabels: nil, sourceBranches: nil, targetBranches: nil }
      end

      it "#{base_output_path}throughput_chart_responses.json" do
        results = record_responses(
          query_string('analytics/merge_request_analytics/graphql/queries/throughput_chart.query.graphql',
            ee: false),
          [filters.merge(startDate: '2020-07-01', endDate: '2020-07-06')]
        )

        expect(results.first.dig('data', 'project', 'mergeRequests', 'count')).to eq(0)
      end

      it "#{base_output_path}throughput_table_responses.json" do
        results = record_responses(
          query_string('analytics/merge_request_analytics/graphql/queries/throughput_table.query.graphql',
            ee: false),
          [filters.merge(startDate: '2019-07-07T00:00:00.000Z', endDate: '2020-07-06T00:00:00.000Z',
            firstPageSize: 20)]
        )

        expect(results.first.dig('data', 'project', 'mergeRequests', 'nodes')).to be_empty
      end
    end
  end
end
