# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Environment details Integration (fixtures)', type: :request,
  feature_category: :continuous_delivery do
  include GraphqlHelpers
  include JavaScriptFixturesHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:reporter) { create(:user, :with_namespace) }
  let_it_be(:group) { create(:group, path: 'environment-details-group') }
  let_it_be(:project, freeze: false) do
    create(:project, :repository, group: group, path: 'environment-details-project', developers: user,
      reporters: reporter)
  end

  let_it_be(:production) do
    create(:environment, project: project, name: 'production', external_url: 'https://production.example.com',
      auto_stop_at: 1.day.from_now)
  end

  let_it_be(:retired) { create(:environment, :stopped, project: project, name: 'retired', external_url: nil) }
  let_it_be(:protected_environment) do
    create(:environment, project: project, name: 'protected', external_url: nil)
  end

  let_it_be(:api_deployment) do
    create(:deployment, :success, environment: production, deployable: nil, sha: project.commit.id)
  end

  let_it_be(:previous_deployment) { deploy(production, :success) }
  let_it_be(:latest_deployment) do
    deploy(production, :success) do |pipeline|
      create(:ci_build, :manual, pipeline: pipeline, name: 'deploy to production', environment: production.name)
      create(:ci_build, :manual, pipeline: pipeline, name: 'close_app', environment: production.name)
    end
  end

  let_it_be(:running_deployment) { deploy(production, :running) }
  let_it_be(:failed_deployment) { deploy(production, :failed) }

  let_it_be(:protected_deployment) do
    create(:protected_branch, :no_one_can_merge, name: 'feature', project: project)

    deploy(protected_environment, :success, ref: 'feature', on_stop: 'close_app') do |pipeline|
      create(:ci_build, :manual, pipeline: pipeline, name: 'close_app', environment: protected_environment.name)
    end
  end

  base_output_path = 'environments/integration/'
  graphql_output_path = 'graphql/environments/integration/'

  def deploy(environment, status, ref: 'master', on_stop: nil)
    sha = project.commit(ref).id
    pipeline = create(:ci_pipeline, project: project, sha: sha, ref: ref)
    build = create(:ci_build, status, pipeline: pipeline, name: 'deploy', ref: ref,
      environment: environment.name)
    yield pipeline if block_given?
    create(:deployment, status, environment: environment, deployable: build, sha: sha, ref: ref, on_stop: on_stop)
  end

  before do
    sign_in(user)
  end

  def get_environment_page(environment)
    get project_environment_path(project, environment)

    expect(response).to have_gitlab_http_status(:ok)
  end

  def details
    Gitlab::Json::SafeParser.parse(Nokogiri::HTML(response.body).at_css('#environments-detail-view')['data-details'])
  end

  def run_query(file, environment, **variables)
    post_graphql(get_graphql_query_as_string("environments/graphql/queries/#{file}"), current_user: user,
      variables: { projectFullPath: project.full_path, environmentName: environment.name, **variables })

    expect_graphql_errors_to_be_empty
  end

  def get_deployments(environment)
    run_query('environment_details.query.graphql', environment, orderBy: { createdAt: 'DESC' }, statuses: [],
      first: 20)
  end

  def deployment_nodes
    graphql_data_at(:project, :environment, :deployments, :nodes)
  end

  it "#{base_output_path}environment_production.html" do
    get_environment_page(production)

    expect(details).to include('external_url' => 'https://production.example.com', 'can_stop_environment' => true,
      'is_environment_available' => true)
    expect(details['auto_stop_at']).to be_present
  end

  it "#{base_output_path}environment_production_reporter.html" do
    sign_in(reporter)

    get_environment_page(production)

    expect(details).to include('can_stop_environment' => false)
  end

  it "#{base_output_path}environment_retired.html" do
    get_environment_page(retired)

    expect(details).to include('can_stop_environment' => true, 'is_environment_available' => false)
  end

  it "#{base_output_path}environment_protected.html" do
    get_environment_page(protected_environment)

    expect(details).to include('can_stop_environment' => false, 'is_environment_available' => true)
  end

  it "#{graphql_output_path}get_environment_details_production.query.graphql.json" do
    get_deployments(production)

    expect(deployment_nodes.pluck('iid')).to eq(
      [failed_deployment, running_deployment, latest_deployment, previous_deployment, api_deployment].map do |d|
        d.iid.to_s
      end
    )
    expect(deployment_nodes.pluck('status')).to eq(%w[FAILED RUNNING SUCCESS SUCCESS SUCCESS])
    expect(deployment_nodes.last['job']).to be_nil
    expect(graphql_data_at(:project, :environment, :last_deployment, :id))
      .to eq(latest_deployment.to_global_id.to_s)
    expect(deployment_nodes.third.dig('job', 'deploymentPipeline', 'jobs', 'nodes').pluck('name'))
      .to include('deploy to production')
  end

  it "#{graphql_output_path}get_environment_details_retired.query.graphql.json" do
    get_deployments(retired)

    expect(deployment_nodes).to be_empty
  end

  it "#{graphql_output_path}get_environment_details_protected.query.graphql.json" do
    get_deployments(protected_environment)

    expect(deployment_nodes.size).to eq(1)
  end

  { production: :production, retired: :retired, protected: :protected_environment }.each do |name, environment|
    it "#{graphql_output_path}get_environment_cluster_agent_#{name}.query.graphql.json" do
      run_query('environment_cluster_agent.query.graphql', public_send(environment))

      expect(graphql_data_at(:project, :environment, :cluster_agent)).to be_nil
    end

    it "#{graphql_output_path}get_environment_freezes_#{name}.query.graphql.json" do
      run_query('deploy_freezes.query.graphql', public_send(environment))

      expect(graphql_data_at(:project, :environment, :deploy_freezes)).to be_empty
    end
  end
end
