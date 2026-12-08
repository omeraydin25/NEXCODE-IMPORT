# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Environments list Integration (fixtures)', type: :request,
  feature_category: :continuous_delivery do
  include GraphqlHelpers
  include JavaScriptFixturesHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:reporter) { create(:user, :with_namespace) }
  let_it_be(:maintainer) { create(:user) }
  let_it_be(:group) { create(:group, path: 'environments-list-group') }
  let_it_be(:project, freeze: false) do
    create(:project, :repository, group: group, path: 'environments-list-project', developers: user,
      reporters: reporter)
  end

  let_it_be(:empty_project, freeze: false) do
    create(:project, group: group, path: 'environments-list-empty-project', developers: user, reporters: reporter)
  end

  let_it_be(:stopped_only_project, freeze: false) do
    create(:project, group: group, path: 'environments-list-stopped-project', developers: user)
  end

  let_it_be(:terminal_project, freeze: false) do
    create(:project, :repository, group: group, path: 'environments-list-terminal-project', developers: user,
      maintainers: maintainer)
  end

  let_it_be(:paged_project, freeze: false) do
    create(:project, group: group, path: 'environments-list-paged-project', developers: user)
  end

  base_output_path = 'environments/integration/'

  def create_environment(name, **attributes)
    create(:environment, project: project, name: name, external_url: nil, **attributes)
  end

  def deploy(environment, status: :success, on_stop: nil)
    project = environment.project
    pipeline = create(:ci_pipeline, project: project, sha: project.commit.id, ref: 'master')
    build = create(:ci_build, :success, pipeline: pipeline)
    yield pipeline if block_given?
    create(:deployment, status, environment: environment, deployable: build, sha: project.commit.id,
      user: user, on_stop: on_stop)
  end

  before_all do
    production = create_environment('production')
    deploy(production) { |pipeline| create(:ci_build, :manual, pipeline: pipeline, name: 'deploy to production') }

    review = create_environment('review', external_url: 'https://review.example.com')
    deploy(review, on_stop: 'close_app') do |pipeline|
      create(:ci_build, :manual, pipeline: pipeline, name: 'close_app')
    end

    delayed = create_environment('delayed')
    deploy(delayed) do |pipeline|
      create(:ci_build, :scheduled, pipeline: pipeline, name: 'delayed job', scheduled_at: 1.year.from_now)
    end

    expired = create_environment('expired')
    deploy(expired) { |pipeline| create(:ci_build, :expired_scheduled, pipeline: pipeline, name: 'expired job') }

    upcoming = create_environment('upcoming')
    deploy(upcoming, status: :running)

    create_environment('idle')
    create_environment('staging/review-1')
    create_environment('staging/review-2')

    create_environment('retired', state: :stopped)
    create_environment('archive/old-1', state: :stopped)
    create_environment('archive/old-2', state: :stopped)

    create(:cluster, :provided_by_gcp, projects: [terminal_project])
    deploy(create(:environment, project: terminal_project, name: 'cluster', external_url: nil))

    create(:environment, :stopped, project: stopped_only_project, name: 'old')
    create_list(:environment, 4, project: paged_project)
  end

  before do
    sign_in(user)
  end

  def get_environments(target_project, **params)
    get project_environments_path(target_project, format: :json), params: { nested: true, **params }

    expect(response).to have_gitlab_http_status(:ok)
  end

  def environments_by_name
    json_response['environments'].index_by { |environment| environment['name'] }
  end

  it "#{base_output_path}environments_index.html" do
    get project_environments_path(project)

    expect(response).to have_gitlab_http_status(:ok)
    expect(response.body).to include('data-can-create-environment="true"')
  end

  it "#{base_output_path}environments_index_reporter.html" do
    sign_in(reporter)

    get project_environments_path(project)

    expect(response).to have_gitlab_http_status(:ok)
    expect(response.body).to include('data-can-create-environment="false"')
  end

  it "#{base_output_path}rest_environments_active.json" do
    get_environments(project, scope: 'active')

    expect(environments_by_name.keys).to match_array(%w[production review delayed expired upcoming idle staging])
    expect(json_response).to include('active_count' => 8, 'stopped_count' => 3)

    environments = environments_by_name
    expect(environments.dig('production', 'latest', 'last_deployment', 'sha')).to eq(project.commit.id)
    expect(environments.dig('production', 'latest', 'has_stop_action')).to be(false)
    expect(environments.dig('review', 'latest', 'has_stop_action')).to be(true)
    expect(environments.dig('review', 'latest', 'external_url')).to eq('https://review.example.com')
    expect(environments.dig('production', 'latest', 'external_url')).to be_nil
    expect(environments.dig('upcoming', 'latest', 'upcoming_deployment')).to be_present
    expect(environments.dig('idle', 'latest', 'last_deployment')).to be_nil
    expect(environments.dig('staging', 'size')).to eq(2)
  end

  it "#{base_output_path}rest_environments_active_reporter.json" do
    sign_in(reporter)

    get_environments(project, scope: 'active')

    expect(environments_by_name.dig('review', 'latest', 'can_stop')).to be(false)
  end

  it "#{base_output_path}rest_environments_stopped.json" do
    get_environments(project, scope: 'stopped')

    expect(environments_by_name.keys).to match_array(%w[retired archive])
    expect(environments_by_name.dig('archive', 'size')).to eq(2)
  end

  it "#{base_output_path}rest_environments_empty.json" do
    get_environments(empty_project, scope: 'active')

    expect(json_response['environments']).to be_empty
    expect(json_response).to include('active_count' => 0, 'stopped_count' => 0)
  end

  it "#{base_output_path}rest_environments_empty_tab.json" do
    get_environments(stopped_only_project, scope: 'active')

    expect(json_response['environments']).to be_empty
    expect(json_response).to include('active_count' => 0, 'stopped_count' => 1)
  end

  it "#{base_output_path}rest_environments_empty_reporter.json" do
    sign_in(reporter)

    get_environments(empty_project, scope: 'active')

    expect(json_response['environments']).to be_empty
    expect(json_response.dig('review_app', 'can_setup_review_app')).to be(false)
  end

  it "#{base_output_path}rest_environments_terminal_maintainer.json" do
    sign_in(maintainer)

    get_environments(terminal_project, scope: 'active')

    expect(environments_by_name.dig('cluster', 'latest', 'terminal_path')).to be_present
  end

  it "#{base_output_path}rest_environments_terminal_developer.json" do
    get_environments(terminal_project, scope: 'active')

    expect(environments_by_name.dig('cluster', 'latest')).not_to have_key('terminal_path')
  end

  context 'with environments spanning two pages' do
    before do
      allow(Kaminari.config).to receive(:default_per_page).and_return(3)
    end

    it "#{base_output_path}rest_environments_page_1.json" do
      get_environments(paged_project, scope: 'active', page: 1)

      expect(json_response['environments'].size).to eq(3)
      expect(response.headers).to include('X-Total-Pages' => '2', 'X-Page' => '1')
    end

    it "#{base_output_path}rest_environments_page_2.json" do
      get_environments(paged_project, scope: 'active', page: 2)

      expect(json_response['environments'].size).to eq(1)
      expect(response.headers).to include('X-Total-Pages' => '2', 'X-Page' => '2')
    end
  end

  context 'with a protected environment' do
    let_it_be(:deployer) { create(:user) }
    let_it_be(:restricted_maintainer) { create(:user) }
    let_it_be(:protected_project, freeze: false) do
      create(:project, :repository, group: group, path: 'environments-list-protected-project',
        maintainers: [deployer, restricted_maintainer])
    end

    before_all do
      environment = create(:environment, project: protected_project, name: 'production', external_url: nil)
      pipeline = create(:ci_pipeline, project: protected_project, sha: protected_project.commit.id, ref: 'master')
      build = create(:ci_build, :success, pipeline: pipeline, environment: environment.name)
      create(:ci_build, :manual, pipeline: pipeline, name: 'deploy to production', environment: environment.name)
      create(:deployment, :success, environment: environment, deployable: build, sha: protected_project.commit.id)
      create(:cluster, :provided_by_gcp, projects: [protected_project])
      create(:protected_environment, project: protected_project, name: environment.name,
        authorize_user_to_deploy: deployer)
    end

    before do
      stub_licensed_features(protected_environments: true)
    end

    def production
      environments_by_name['production']['latest']
    end

    it "#{base_output_path}rest_environments_protected_deployer.json" do
      sign_in(deployer)

      get_environments(protected_project, scope: 'active')

      expect(production).to include('can_stop' => true, 'terminal_path' => be_present)
      expect(production.dig('last_deployment', 'manual_actions').pluck('playable')).to eq([true])
      expect(production.dig('last_deployment', 'deployable', 'retry_path')).to be_present
    end

    it "#{base_output_path}rest_environments_protected_restricted.json" do
      sign_in(restricted_maintainer)

      get_environments(protected_project, scope: 'active')

      expect(production).to include('can_stop' => false)
      expect(production).not_to have_key('terminal_path')
      expect(production.dig('last_deployment', 'manual_actions').pluck('playable')).to eq([false])
      expect(production.dig('last_deployment', 'deployable')).not_to have_key('retry_path')
    end
  end

  context 'with an open alert' do
    let_it_be(:alert_project, freeze: false) do
      create(:project, group: group, path: 'environments-list-alert-project', developers: user)
    end

    let_it_be(:environment) { create(:environment, project: alert_project, name: 'monitored', external_url: nil) }

    before_all do
      create(:alert_management_alert, :triggered, :prometheus, title: 'HTTP Error Rate', project: alert_project,
        environment: environment)
      create(:alert_management_alert, :resolved, project: alert_project,
        environment: create(:environment, project: alert_project, name: 'recovered', external_url: nil))
    end

    before do
      stub_licensed_features(environment_alerts: true)
    end

    it "#{base_output_path}rest_environments_alert.json" do
      get_environments(alert_project, scope: 'active')

      expect(environments_by_name.dig('monitored', 'latest', 'has_opened_alert')).to be(true)
      expect(environments_by_name.dig('recovered', 'latest', 'has_opened_alert')).to be(false)
    end

    it "graphql/environments/integration/environment.query.graphql.json" do
      post_graphql(get_graphql_query_as_string('environments/graphql/queries/environment.query.graphql', ee: true),
        current_user: user, variables: { fullPath: alert_project.full_path, environmentName: environment.name })

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:project, :environment, :latest_opened_most_severe_alert))
        .to include('title' => 'HTTP Error Rate', 'severity' => 'CRITICAL')
    end
  end
end
