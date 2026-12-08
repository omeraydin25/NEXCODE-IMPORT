# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Job details Integration (JavaScript fixtures)', type: :request, feature_category: :continuous_integration do
  include ApiHelpers
  include GraphqlHelpers
  include JavaScriptFixturesHelpers
  include Ci::PipelineVariableHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:developer) { create(:user) }
  let_it_be(:reporter) { create(:user) }
  let_it_be(:namespace) { create(:namespace, name: 'frontend-fixtures') }
  let_it_be(:project, freeze: false) do
    create(:project, :repository, namespace: namespace, path: 'job-details-project')
  end

  let_it_be(:pipeline) { create(:ci_pipeline, project: project, sha: project.commit.sha, ref: 'master') }
  let_it_be(:build) { with_job_log(create(:ci_build, :success, :coverage, pipeline: pipeline)) }
  # Kept off `pipeline` so the recorded stage fixtures stay unchanged.
  let_it_be(:manual_pipeline) { create(:ci_pipeline, project: project, sha: project.commit.sha, ref: 'master') }
  let_it_be(:manual_build) { create(:ci_build, :manual, pipeline: manual_pipeline) }
  let_it_be(:manual_build_with_inputs) do
    create(:ci_build, :manual, pipeline: manual_pipeline, options: {
      inputs: {
        environment: { type: 'string', description: 'Target environment' },
        version: { type: 'string', default: '1.0' },
        debug: { type: 'boolean', default: false }
      }
    })
  end

  base_output_path = 'graphql/ci/job_details/integration/'

  before_all do
    project.update!(ci_pipeline_variables_minimum_override_role: :maintainer)
    project.add_maintainer(user)
    project.add_developer(developer)
    project.add_reporter(reporter)
    project.enable_ci
  end

  before do
    sign_in(user)
  end

  def get_stage_json
    get stage_project_pipeline_path(project, pipeline, format: :json), params: { stage: 'test', retried: 1 }
  end

  describe GraphQL::Query do
    it "#{base_output_path}get_job.query.graphql.json" do
      query = get_graphql_query_as_string('ci/job_details/graphql/queries/get_job.query.graphql')

      post_graphql(query, current_user: user, variables: { fullPath: project.full_path, id: build.to_global_id.to_s })

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:project, :job, :name)).to eq(build.name)
    end

    it "#{base_output_path}get_job_manual.query.graphql.json" do
      query = get_graphql_query_as_string('ci/job_details/graphql/queries/get_job.query.graphql')

      post_graphql(query, current_user: user, variables: { fullPath: project.full_path, id: manual_build_gid })

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:project, :job, :manual_job)).to be(true)
    end

    it "#{base_output_path}get_job_manual_with_inputs.query.graphql.json" do
      query = get_graphql_query_as_string('ci/job_details/graphql/queries/get_job.query.graphql')

      post_graphql(query, current_user: user,
        variables: { fullPath: project.full_path, id: manual_build_with_inputs.to_global_id.to_s })

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:project, :job, :inputs_spec, :name)).to include('environment')
    end

    it "#{base_output_path}get_job_inputs.query.graphql.json" do
      post_graphql(get_job_inputs_query, current_user: user,
        variables: { fullPath: project.full_path, id: manual_build_gid })

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:project, :job, :inputs_spec)).to be_empty
    end

    it "#{base_output_path}get_job_inputs_with_inputs.query.graphql.json" do
      post_graphql(get_job_inputs_query, current_user: user,
        variables: { fullPath: project.full_path, id: manual_build_with_inputs.to_global_id.to_s })

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:project, :job, :inputs_spec, :name)).to include('environment')
    end
  end

  describe GraphQL::Query, 'mutations' do
    it "#{base_output_path}play_job_with_inputs.mutation.graphql.json" do
      build_to_play = create(:ci_build, :manual, pipeline: manual_pipeline)

      post_graphql(play_job_with_inputs_mutation, current_user: user, variables: {
        id: build_to_play.to_global_id.to_s,
        variables: [{ key: 'key_name', value: 'key_value' }],
        inputs: []
      })

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:job_play, :errors)).to be_empty
    end

    it "#{base_output_path}play_job_with_inputs_error.mutation.graphql.json" do
      post_graphql(play_job_with_inputs_mutation, current_user: user, variables: {
        id: manual_build_with_inputs.to_global_id.to_s,
        variables: [],
        inputs: [{ name: 'unknown_input', value: 'value' }]
      })

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:job_play, :errors)).to include(match(/Unknown input/))
      expect(graphql_data_at(:job_play, :job)).to be_nil
    end
  end

  describe 'REST endpoints' do
    describe 'job' do
      it "#{base_output_path}job.json" do
        get project_job_path(project, build, format: :json)

        expect(response).to be_successful
        expect(json_response).to include('has_trace' => true, 'erase_path' => erase_project_job_path(project, build))
      end

      # What Rails leaves behind after a real erase: no log, no artifacts, so no erase action.
      it "#{base_output_path}job_erased.json" do
        erased_build = create(:ci_build, :success, :erased, pipeline: pipeline)

        get project_job_path(project, erased_build, format: :json)

        expect(response).to be_successful
        expect(json_response).to include('has_trace' => false)
        expect(json_response['erased_at']).to be_present
        expect(json_response).not_to have_key('erase_path')
      end

      it "#{base_output_path}job_no_trace.json" do
        no_trace_build = create(:ci_build, :success, :unarchived_trace_artifact, :coverage, pipeline: pipeline)

        get project_job_path(project, no_trace_build, format: :json)

        expect(response).to be_successful
        expect(json_response).to include('has_trace' => false)
      end

      it "#{base_output_path}job_parallel.json" do
        parallel_build = create_parallel_build

        get project_job_path(project, parallel_build, format: :json)

        expect(response).to be_successful
        expect(json_response).to include('has_trace' => true, 'test_suite_name' => 'rspec')
      end

      it "#{base_output_path}job_manual.json" do
        get project_job_path(project, manual_build, format: :json)

        expect(response).to be_successful
        expect(json_response).to include('playable' => true, 'has_trace' => false)
      end

      it "#{base_output_path}job_manual_with_inputs.json" do
        get project_job_path(project, manual_build_with_inputs, format: :json)

        expect(response).to be_successful
        expect(json_response).to include('playable' => true, 'has_trace' => false)
      end

      it "#{base_output_path}job_failed.json" do
        failed_build = create(:ci_build, :failed, :trace_live, pipeline: pipeline)

        get project_job_path(project, failed_build, format: :json)

        expect(response).to be_successful
        expect(json_response.dig('status', 'group')).to eq('failed')
        expect(json_response['new_issue_path']).to include(CGI.escape("Job Failed ##{failed_build.id}"))
      end

      it "#{base_output_path}job_waiting_for_resource.json" do
        resource_group = create(:ci_resource_group, project: project)
        resource_group.assign_resource_to(create(:ci_build, pipeline: pipeline))

        get_job_json(create(:ci_build, :waiting_for_resource, pipeline: pipeline, resource_group: resource_group))

        expect(json_response.dig('status', 'illustration', 'title')).to include(resource_group.key)
      end

      it "#{base_output_path}job_forward_deployment_failure.json" do
        get_job_json(create(:ci_build, :forward_deployment_failure, pipeline: pipeline))

        expect(json_response).to include('failure_reason' => 'forward_deployment_failure')
        expect(json_response['retry_path']).to be_present
      end
    end

    describe 'job pipeline' do
      it "#{base_output_path}job_detached_merge_request_pipeline.json" do
        get_job_json(merge_request_build(:with_detached_merge_request_pipeline))

        expect(json_response.dig('pipeline', 'merge_request', 'iid')).to be_present
        expect(json_response.dig('pipeline', 'flags', 'merge_request_pipeline')).to be(false)
      end

      it "#{base_output_path}job_merge_request_pipeline.json" do
        get_job_json(merge_request_build(:with_merge_request_pipeline))

        expect(json_response.dig('pipeline', 'flags', 'merge_request_pipeline')).to be(true)
      end
    end

    describe 'job empty states' do
      it "#{base_output_path}job_scheduled.json" do
        get_job_json(create(:ci_build, :scheduled, pipeline: pipeline))

        expect(json_response.dig('status', 'action', 'method')).to eq('post')
      end

      it "#{base_output_path}job_created.json" do
        get_job_json(create(:ci_build, :created, pipeline: pipeline))

        expect(json_response.dig('status', 'group')).to eq('created')
      end

      it "#{base_output_path}job_pending.json" do
        create(:ci_runner, :instance, :online)

        get_job_json(create(:ci_build, :pending, pipeline: pipeline))

        expect(json_response).to include('stuck' => false)
      end

      it "#{base_output_path}job_canceled.json" do
        get_job_json(with_job_log(create(:ci_build, :canceled, pipeline: pipeline)))

        expect(json_response).to include('has_trace' => true)
        expect(json_response['retry_path']).to be_present
      end

      it "#{base_output_path}job_canceled_without_log.json" do
        get_job_json(create(:ci_build, :canceled, pipeline: pipeline))

        expect(json_response).to include('has_trace' => false)
      end

      it "#{base_output_path}job_skipped.json" do
        get_job_json(create(:ci_build, :skipped, pipeline: pipeline))

        expect(json_response.dig('status', 'group')).to eq('skipped')
      end
    end

    describe 'stuck job' do
      it "#{base_output_path}job_stuck_paused_runner.json" do
        get_job_json(stuck_build(runner: create(:ci_runner, :instance, :paused)))

        expect(json_response).to include('stuck' => true)
        expect(json_response['runners']).to include('available' => false)
      end

      it "#{base_output_path}job_stuck_paused_runner_with_tags.json" do
        get_job_json(stuck_build(runner: create(:ci_runner, :instance, :paused), tag_list: %w[docker linux]))

        expect(json_response).to include('stuck' => true, 'tags' => %w[docker linux])
      end

      it "#{base_output_path}job_stuck_offline_runner.json" do
        get_job_json(stuck_build(runner: create(:ci_runner, :instance)))

        expect(json_response).to include('stuck' => true)
        expect(json_response['runners']).to include('available' => true, 'online' => false)
      end
    end

    describe 'job artifacts' do
      it "#{base_output_path}job_artifacts_expiring.json" do
        get_job_json(artifacts_build(expire_at: 7.days.from_now))

        expect(json_response['artifact']).to include('expired' => false, 'locked' => false)
        expect(json_response['artifact'].keys).to include('download_path', 'keep_path')
      end

      it "#{base_output_path}job_artifacts_without_expiry.json" do
        get_job_json(artifacts_build(expire_at: nil))

        expect(json_response['artifact']).to include('download_path')
        expect(json_response['artifact']).not_to have_key('keep_path')
      end

      it "#{base_output_path}job_artifacts_expiring_reporter.json" do
        get_job_json(artifacts_build(expire_at: 7.days.from_now), as: reporter)

        expect(json_response['artifact']).to include('expired' => false)
        expect(json_response['artifact']).not_to have_key('keep_path')
      end

      it "#{base_output_path}job_artifacts_expiring_locked.json" do
        get_job_json(artifacts_build(expire_at: 7.days.from_now, locked: true))

        expect(json_response['artifact']).to include('locked' => true)
        expect(json_response['artifact']).to have_key('keep_path')
      end

      it "#{base_output_path}job_artifacts_expired.json" do
        get_job_json(artifacts_build(expire_at: 7.days.ago))

        expect(json_response['artifact']).to include('expired' => true, 'locked' => false)
        expect(json_response['artifact']).not_to have_key('keep_path')
      end

      it "#{base_output_path}job_artifacts_expired_locked.json" do
        get_job_json(artifacts_build(expire_at: 7.days.ago, locked: true))

        expect(json_response['artifact']).to include('expired' => true, 'locked' => true)
        expect(json_response['artifact']).to have_key('keep_path')
      end
    end

    describe 'job trigger variables' do
      it "#{base_output_path}job_triggered_developer.json" do
        get_job_json(triggered_build, as: developer)

        expect(json_response.dig('trigger', 'variables')).to contain_exactly(include('key' => 'TRIGGER_KEY_1'))
        expect(json_response.dig('trigger', 'variables', 0)).not_to have_key('value')
      end

      it "#{base_output_path}job_triggered_maintainer.json" do
        get_job_json(triggered_build)

        expect(json_response.dig('trigger', 'variables'))
          .to contain_exactly(include('key' => 'TRIGGER_KEY_1', 'value' => 'TRIGGER_VALUE_1'))
      end
    end

    describe 'job environment' do
      let_it_be(:environment) { create(:environment, name: 'production', project: project) }

      it "#{base_output_path}job_deployed.json" do
        get_job_json(deployed_build)

        expect(json_response.dig('deployment_status', 'status')).to eq('last')
      end

      it "#{base_output_path}job_deployed_with_cluster.json" do
        get_job_json(deployed_build(cluster: create(:cluster, :provided_by_user, projects: [project])))

        expect(json_response.dig('deployment_cluster', 'path')).to be_present
      end

      it "#{base_output_path}job_deployed_with_cluster_reporter.json" do
        get_job_json(deployed_build(cluster: create(:cluster, :provided_by_user, projects: [project])), as: reporter)

        expect(json_response.dig('deployment_cluster', 'name')).to be_present
        expect(json_response['deployment_cluster']).not_to have_key('path')
      end

      it "#{base_output_path}job_deployment_failed.json" do
        get_job_json(create(:ci_build, :failed, :trace_artifact, environment: environment.name, pipeline: pipeline))

        expect(json_response.dig('deployment_status', 'status')).to eq('failed')
      end

      it "#{base_output_path}job_deploying.json" do
        get_job_json(create(:ci_build, :running, :trace_live, environment: environment.name, pipeline: pipeline))

        expect(json_response.dig('deployment_status', 'status')).to eq('creating')
        expect(json_response.dig('deployment_status', 'environment', 'last_deployment')).to be_nil
      end

      it "#{base_output_path}job_deploying_with_last_deployment.json" do
        create(:deployment, :success, environment: environment)

        get_job_json(create(:ci_build, :running, :trace_live, environment: environment.name, pipeline: pipeline))

        expect(json_response.dig('deployment_status', 'status')).to eq('creating')
        expect(json_response.dig('deployment_status', 'environment', 'last_deployment')).to be_present
      end

      it "#{base_output_path}job_stops_environment.json" do
        get_job_json(create(:ci_build, :success, :trace_live, environment: environment.name, pipeline: pipeline,
          options: { environment: { action: 'stop' } }))

        expect(json_response.dig('deployment_status', 'action')).to eq('stop')
      end

      it "#{base_output_path}job_outdated_deployment.json" do
        get_job_json(outdated_build)

        expect(json_response.dig('deployment_status', 'status')).to eq('out_of_date')
        expect(json_response.dig('deployment_status', 'environment', 'last_deployment', 'deployable', 'build_path'))
          .to be_present
      end

      it "#{base_output_path}job_outdated_deployment_without_deployable.json" do
        get_job_json(outdated_build(last_deployable: false))

        expect(json_response.dig('deployment_status', 'status')).to eq('out_of_date')
        expect(json_response.dig('deployment_status', 'environment', 'last_deployment', 'deployable')).to be_nil
      end
    end

    it "#{base_output_path}trace.json" do
      get trace_project_job_path(project, build, format: :json)

      expect(response).to be_successful
      expect(json_response).to include('complete' => true)
      expect(json_response['lines']).to be_present
    end

    it "#{base_output_path}test_report_summary.json" do
      parallel_build = create_parallel_build

      get test_report_summary_project_job_path(project, parallel_build, format: :json)

      expect(response).to be_successful
    end

    describe 'stage' do
      it "#{base_output_path}stage.json" do
        get_stage_json

        expect(response).to be_successful
        expect(json_response['latest_statuses'].pluck('name')).to eq([build.name])
        expect(json_response['retried']).to eq([])
      end

      it "#{base_output_path}stage_failed.json" do
        create(:ci_build, :failed, :trace_live, pipeline: pipeline)

        get_stage_json

        expect(response).to be_successful
        expect(json_response['latest_statuses'].map { |job| job.dig('status', 'group') }).to include('failed')
      end

      it "#{base_output_path}stage_failed_retried.json" do
        with_job_log(create(:ci_build, :failed, :retried, pipeline: pipeline))

        get_stage_json

        expect(response).to be_successful
        expect(json_response['retried'].map { |job| job.dig('status', 'tooltip') }).to all(end_with('(retried)'))
        expect(json_response['retried']).not_to be_empty
      end

      it "#{base_output_path}stage_html_job_name.json" do
        html_pipeline = create(:ci_pipeline, project: project, sha: project.commit.sha, ref: 'master')
        create(:ci_build, :success, pipeline: html_pipeline, name: html_job_name)

        get stage_project_pipeline_path(project, html_pipeline, format: :json), params: { stage: 'test', retried: 1 }

        expect(response).to be_successful
        expect(json_response['latest_statuses'].pluck('name')).to eq([html_job_name])
      end
    end
  end

  def html_job_name
    '<img src=x onerror=alert(document.domain)>'
  end

  def get_job_json(build, as: user)
    sign_in(as)
    get project_job_path(project, build, format: :json)

    expect(response).to be_successful
  end

  def merge_request_build(pipeline_trait)
    merge_request = create(:merge_request, pipeline_trait, source_project: project, target_project: project)

    create(:ci_build, pipeline: merge_request.all_pipelines.find(&:merge_request?))
  end

  def stuck_build(**attributes)
    create(:ci_build, :pending, pipeline: pipeline, **attributes)
  end

  def artifacts_build(expire_at:, locked: false)
    artifacts_pipeline = create(:ci_pipeline, project: project, sha: project.commit.sha, ref: 'master')
    locked ? artifacts_pipeline.artifacts_locked! : artifacts_pipeline.unlocked!
    build = create(:ci_build, :success, :trace_artifact, pipeline: artifacts_pipeline)
    create(:ci_job_artifact, :archive, job: build, expire_at: expire_at)
    build.update!(artifacts_expire_at: expire_at)

    build
  end

  def triggered_build
    trigger_pipeline = create(:ci_pipeline, project: project, sha: project.commit.sha,
      trigger: create(:ci_trigger, project: project))
    create_or_replace_pipeline_variables(trigger_pipeline, { key: 'TRIGGER_KEY_1', value: 'TRIGGER_VALUE_1' })

    create(:ci_build, :success, :trace_artifact, pipeline: trigger_pipeline)
  end

  def deployed_build(cluster: nil)
    deployment = create(:deployment, :success, environment: environment, project: project)
    create(:deployment_cluster, cluster: cluster, deployment: deployment) if cluster

    create(:ci_build, :success, :trace_live, environment: environment.name, pipeline: pipeline, deployment: deployment)
  end

  def outdated_build(last_deployable: true)
    staging = create(:environment, name: 'staging', project: project)
    build = create(:ci_build, :success, :trace_artifact, environment: staging.name, pipeline: pipeline)
    create(:deployment, :success, environment: staging, deployable: build, finished_at: 2.hours.ago)
    last_build = create(:ci_build, :success, :trace_artifact, environment: staging.name, pipeline: pipeline)
    create(:deployment, :success, environment: staging, deployable: last_deployable ? last_build : nil,
      finished_at: 1.hour.ago)

    build
  end

  def manual_build_gid
    manual_build.to_global_id.to_s
  end

  def get_job_inputs_query
    get_graphql_query_as_string('ci/job_details/graphql/queries/get_job_inputs.query.graphql')
  end

  def play_job_with_inputs_mutation
    get_graphql_query_as_string('ci/job_details/graphql/mutations/job_play_with_inputs.mutation.graphql')
  end

  def create_parallel_build
    with_job_log(create(:ci_build, :success, :report_results, name: 'rspec 1/2', pipeline: pipeline,
      options: { parallel: { number: 1, total: 2 } }))
  end

  def with_job_log(build)
    log = (1..10).map { |i| "Line #{i} GroupsHelper" }.join("\n")

    Gitlab::ExclusiveLease.skipping_transaction_check do
      build.trace.send(:unsafe_set, log)
      build.trace.archive!
    end

    build
  end
end
