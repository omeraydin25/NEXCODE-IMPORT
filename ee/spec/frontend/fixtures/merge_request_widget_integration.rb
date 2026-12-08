# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Merge request widget Integration (fixtures)', type: :request, feature_category: :code_review_workflow do
  include GraphqlHelpers
  include JavaScriptFixturesHelpers
  include ProjectForksHelper
  include ReactiveCachingHelpers

  let_it_be(:user) { create(:user, :with_namespace) }
  let_it_be(:group) { create(:group, path: 'merge-request-widget-group') }

  let(:viewer) { user }
  let(:response) { widget_recording(merge_request, viewer).to_json }
  let(:recording) { Gitlab::Json::SafeParser.parse(response) }

  output_path = 'merge_request_widget/integration/'

  def widget_queries
    {
      'getStateEE' => ['vue_merge_request_widget/queries/get_state.query.graphql', true],
      'mergeChecks' => ['vue_merge_request_widget/queries/merge_checks.query.graphql', false],
      'mergeWidget' => ['vue_merge_request_widget/queries/states/merge_widget.query.graphql', false],
      'approvedByEE' => ['vue_merge_request_widget/components/approvals/queries/approvals.query.graphql', true],
      'getBlockingMergeRequests' => ['vue_merge_request_widget/queries/blocking_merge_requests.query.graphql', true],
      'getDuoAgentSessionsOnMergeRequest' => [
        'ai/shared/widgets/graphql/get_duo_agent_sessions_on_merge_request.query.graphql', true
      ],
      'securityReportsDownloadPaths' => [
        'vue_merge_request_widget/widgets/security_reports/graphql/' \
          'security_report_merge_request_download_paths.query.graphql',
        false
      ],
      'addReviewerPermissions' => ['merge_requests/components/reviewers/queries/user_permissions.query.graphql', false],
      'autoMergeEnabledEE' => ['vue_merge_request_widget/queries/states/auto_merge_enabled.query.graphql', true],
      'rebaseQueryEE' => ['vue_merge_request_widget/queries/states/rebase.query.graphql', true],
      'workInProgress' => ['vue_merge_request_widget/queries/states/conflicts.query.graphql', false],
      'getMergeRequestMergeSource' => ['vue_merge_request_widget/queries/states/merge_source.query.graphql', false],
      'getFixPipelineWorkflows' => ['vue_merge_request_widget/queries/get_fix_pipeline_workflows.query.graphql', true],
      'getDependencyBumpBreakingChangesAvailable' => [
        'vue_merge_request_widget/queries/get_dependency_bump_breaking_changes_available.query.graphql', true
      ]
    }
  end

  def create_widget_project(name, **attributes)
    create(:project, :repository, group: group, path: "widget-#{name}", maintainers: user, **attributes)
  end

  def create_widget_merge_request(project, *traits, **attributes)
    create(:merge_request, *traits, source_project: project, target_project: project,
      source_branch: 'feature', target_branch: 'master', **attributes)
  end

  def create_head_pipeline(merge_request, **attributes)
    create(:ci_pipeline, project: merge_request.target_project, ref: merge_request.source_branch,
      sha: merge_request.diff_head_sha, head_pipeline_of: merge_request, **attributes)
  end

  def get_json(path)
    get path

    Gitlab::Json::SafeParser.parse(integration_session.response.body)
  end

  def get_report_json(path)
    return unless path

    get path
    expect(integration_session.response).to have_gitlab_http_status(:ok)
    Gitlab::Json::SafeParser.parse(integration_session.response.body)
  end

  def run_widget_query(merge_request, path, ee)
    project_path = merge_request.target_project.full_path
    variables = { projectPath: project_path, fullPath: project_path, iid: merge_request.iid.to_s,
                  reportTypes: %w[SAST SECRET_DETECTION], search: '' }
    # Not `post_graphql`: it reads `response`, which is the recording being built.
    post api('/', viewer, version: 'graphql'),
      params: { query: get_graphql_query_as_string(path, ee: ee), variables: variables.to_json }

    Gitlab::Json::SafeParser.parse(integration_session.response.body).tap do |body|
      expect(body['errors']).to be_blank
    end
  end

  def widget_recording(merge_request, viewer)
    viewer ? sign_in(viewer) : sign_out(:user)
    get project_merge_request_path(merge_request.target_project, merge_request)

    script = Nokogiri::HTML(integration_session.response.body).css('script').map(&:text).join
    data = Gitlab::Json::SafeParser.parse(script[/window\.gl\.mrWidgetData = (\{.*\})$/, 1])
    # The page assigns more fields one by one, as single-quoted `escape_javascript` strings.
    script.scan(/window\.gl\.mrWidgetData\.(\w+) = '((?:[^'\\]|\\.)*)';/) do |key, value|
      data[key] = Gitlab::Json::SafeParser.parse(%("#{value.gsub("\\'", "'")}"))
    end

    cached_widget = get_json(data['merge_request_cached_widget_path'])

    {
      mrWidgetData: data,
      widget: get_json(data['merge_request_widget_path']),
      cachedWidget: cached_widget,
      environments: get_json(data['ci_environments_status_path']),
      basic: get_json(data['merge_request_basic_path']),
      testReports: get_report_json(cached_widget['test_reports_path']),
      exposedArtifacts: get_report_json(cached_widget['exposed_artifacts_path']),
      graphql: widget_queries.to_h { |name, (path, ee)| [name, run_widget_query(merge_request, path, ee)] }
    }.compact
  end

  def cache_report(merge_request, service_class)
    # The endpoints answer from the reactive cache, which a worker fills while the widget polls.
    args = [service_class.name, user.id, nil]

    write_reactive_cache(merge_request, merge_request.reload.calculate_reactive_cache(*args), *args)
  end

  def head_pipeline
    recording.dig('cachedWidget', 'pipeline')
  end

  def merge_widget_permissions
    recording.dig('graphql', 'mergeWidget', 'data', 'project', 'mergeRequest', 'userPermissions')
  end

  def merge_check_permissions
    recording.dig('graphql', 'mergeChecks', 'data', 'project', 'mergeRequest', 'userPermissions')
  end

  context 'when the merge request is ready to merge' do
    let(:merge_request) { create_widget_merge_request(create_widget_project('ready')) }

    it "#{output_path}ready.json" do
      expect(recording['mrWidgetData']).to include('ci_troubleshooting_docs_path' => help_page_path('ci/debugging.md'))
      expect(Gitlab::Json::SafeParser.parse(recording['mrWidgetData']['dismissal_descriptions'])).to be_a(Hash)
      expect(recording['widget']).to include('has_ci' => false)
      expect(recording['cachedWidget']).to include('merge_status' => 'can_be_merged')
    end
  end

  context 'when the pipeline deployed to an environment' do
    let(:project) { create_widget_project('deployed') }
    let(:merge_request) { create_widget_merge_request(project) }
    let(:environment) do
      create(:environment, project: project, name: 'review/feature', external_url: 'https://review-feature.example.com')
    end

    before do
      pipeline = create_head_pipeline(merge_request, status: :success)
      build = create(:ci_build, :with_deployment, :success, environment: environment.name, pipeline: pipeline)
      build.deployment.update!(status: :success)
    end

    it "#{output_path}deployed.json" do
      expect(recording['environments']).to contain_exactly(
        a_hash_including('name' => 'review/feature', 'external_url' => 'https://review-feature.example.com',
          'status' => 'success')
      )
      expect(recording['widget']).to include('available_auto_merge_strategies' => [])
      expect(merge_check_permissions).to include('canMerge' => true)
    end
  end

  context 'when the project uses an external CI service' do
    let(:project) { create_widget_project('external-ci') }
    let(:merge_request) { create_widget_merge_request(project) }

    before do
      create(:drone_ci_integration, project: project)
    end

    it "#{output_path}external_ci.json" do
      expect(recording['widget']).to include('has_ci' => true)
      expect(recording['widget']).not_to have_key('ci_status')
    end
  end

  context 'when the pipeline is blocked and must succeed' do
    let(:project) { create_widget_project('blocked-pipeline', only_allow_merge_if_pipeline_succeeds: true) }
    let(:merge_request) { create_widget_merge_request(project) }

    before do
      pipeline = create_head_pipeline(merge_request, status: :manual)
      create(:ci_build, :manual, pipeline: pipeline)
    end

    it "#{output_path}blocked_pipeline.json" do
      expect(recording.dig('graphql', 'mergeChecks', 'data', 'project', 'mergeRequest', 'mergeabilityChecks'))
        .to include(a_hash_including('identifier' => 'CI_MUST_PASS', 'status' => 'FAILED'))
    end
  end

  context 'when the pipeline is pending' do
    let(:project) { create_widget_project('pending-pipeline') }
    let(:merge_request) { create_widget_merge_request(project) }

    before do
      pipeline = create_head_pipeline(merge_request, status: :pending)
      create(:ci_build, :pending, pipeline: pipeline)
    end

    it "#{output_path}pending_pipeline.json" do
      expect(recording['widget']).to include('ci_status' => 'pending',
        'available_auto_merge_strategies' => [AutoMergeService::STRATEGY_MERGE_WHEN_CHECKS_PASS])
      expect(head_pipeline['details']).to include('event_type_name' => 'Pipeline')
      expect(head_pipeline['ref']).to include('branch' => true)
    end
  end

  context 'with the pipeline states that change the merge button' do
    {
      true => { failed: 'FAILED', canceled: 'FAILED', skipped: 'FAILED', success: 'SUCCESS', running: 'CHECKING' },
      false => { failed: 'INACTIVE' }
    }.each do |must_succeed, check_statuses|
      context "when pipelines #{must_succeed ? 'must' : "don't have to"} succeed" do
        check_statuses.each do |status, check_status|
          context "when the head pipeline status is #{status}" do
            let(:project) do
              create_widget_project("#{status}-pipeline#{'-must-succeed' if must_succeed}",
                only_allow_merge_if_pipeline_succeeds: must_succeed)
            end

            let(:merge_request) { create_widget_merge_request(project) }

            before do
              pipeline = create_head_pipeline(merge_request, status: status)
              create(:ci_build, status, pipeline: pipeline)
            end

            it "#{output_path}#{status}_pipeline#{'_must_succeed' if must_succeed}.json" do
              expect(recording['widget']).to include('ci_status' => status.to_s)
              expect(recording.dig('graphql', 'mergeChecks', 'data', 'project', 'mergeRequest', 'mergeabilityChecks'))
                .to include(a_hash_including('identifier' => 'CI_MUST_PASS', 'status' => check_status))
            end
          end
        end
      end
    end
  end

  context 'when the head pipeline runs for the merge request' do
    let(:project) { create_widget_project("#{pipeline_type.dasherize}-#{from_fork ? 'fork' : 'parent'}") }
    let(:source_project) { from_fork ? fork_project(project, user, repository: true) : project }
    let(:merge_request) do
      create(:merge_request, :"with_#{pipeline_type}_pipeline", source_project: source_project,
        target_project: project, source_branch: 'feature', target_branch: 'master', **pipeline_attributes)
    end

    before do
      merge_request.update_head_pipeline
    end

    [false, true].each do |fork|
      context "when the source project #{fork ? 'is' : 'is not'} a fork" do
        let(:from_fork) { fork }

        context 'with a detached merge request pipeline' do
          let(:pipeline_type) { 'detached_merge_request' }
          let(:pipeline_attributes) { {} }

          it "#{output_path}detached_pipeline#{'_from_fork' if fork}.json" do
            expect(head_pipeline['details']).to include('event_type_name' => 'Merge request pipeline')
            expect(head_pipeline.dig('details', 'status')).to include('label' => 'pending')
            expect(head_pipeline['project_path']).to eq("/#{source_project.full_path}")
          end
        end

        context 'with a merged results pipeline' do
          let(:pipeline_type) { 'merge_request' }
          let(:pipeline_attributes) { { merge_sha: source_project.commit.sha } }

          it "#{output_path}merged_results_pipeline#{'_from_fork' if fork}.json" do
            expect(head_pipeline['details']).to include('event_type_name' => 'Merged results pipeline')
            expect(head_pipeline.dig('details', 'status')).to include('label' => 'pending')
            expect(head_pipeline['project_path']).to eq("/#{source_project.full_path}")
          end
        end
      end
    end
  end

  context 'when the pipeline has code coverage' do
    let(:project) { create_widget_project('coverage') }
    let(:merge_request) { create_widget_merge_request(project) }

    before do
      pipeline = create_head_pipeline(merge_request, status: :success)
      create(:ci_build, :success, :coverage, pipeline: pipeline)
    end

    it "#{output_path}coverage.json" do
      expect(head_pipeline).to include('coverage' => '99.90')
    end
  end

  context 'when the pipeline has no status yet' do
    let(:project) { create_widget_project('created-pipeline') }
    let(:merge_request) { create_widget_merge_request(project) }

    before do
      # The pipeline is not the head pipeline, which the flag reports as missing.
      stub_feature_flags(show_missing_mr_pipeline_state: false)

      pipeline = create(:ci_pipeline, project: project, ref: merge_request.source_branch,
        sha: merge_request.diff_head_sha)
      create(:ci_build, pipeline: pipeline)
    end

    it "#{output_path}created_pipeline.json" do
      expect(recording['widget']).to include('has_ci' => true)
    end
  end

  context 'when the pipeline must succeed but the project has no CI' do
    let(:project) { create_widget_project('no-ci', only_allow_merge_if_pipeline_succeeds: true) }
    let(:merge_request) { create_widget_merge_request(project) }

    it "#{output_path}must_succeed_without_ci.json" do
      expect(recording['widget']).to include('has_ci' => false,
        'available_auto_merge_strategies' => [AutoMergeService::STRATEGY_MERGE_WHEN_CHECKS_PASS])
      expect(recording.dig('graphql', 'getStateEE', 'data', 'project', 'onlyAllowMergeIfPipelineSucceeds')).to be(true)
    end
  end

  context 'when auto-merge failed' do
    let(:project) { create_widget_project('auto-merge-failed') }
    let(:merge_request) do
      create_widget_merge_request(project, auto_merge_enabled: true,
        auto_merge_strategy: AutoMergeService::STRATEGY_MERGE_WHEN_CHECKS_PASS, merge_user: user,
        merge_error: 'Something went wrong')
    end

    it "#{output_path}auto_merge_failed.json" do
      expect(recording.dig('graphql', 'getStateEE', 'data', 'project', 'mergeRequest', 'mergeError'))
        .to eq('Something went wrong')
    end
  end

  context 'when fast-forward merge is not possible' do
    let(:project) { create_widget_project("ff-#{automatic_rebase}", merge_requests_ff_only_enabled: true) }
    let(:merge_request) { create_widget_merge_request(project, merge_user: user, merge_status: :cannot_be_merged) }

    before do
      project.project_setting.update!(automatic_rebase_enabled: automatic_rebase)
    end

    context 'with automatic rebase' do
      let(:automatic_rebase) { true }

      it "#{output_path}fast_forward_with_automatic_rebase.json" do
        expect(recording.dig('graphql', 'mergeChecks', 'data', 'project', 'mergeRequest', 'mergeabilityChecks'))
          .not_to include(a_hash_including('identifier' => 'NEED_REBASE', 'status' => 'FAILED'))
      end
    end

    context 'without automatic rebase' do
      let(:automatic_rebase) { false }

      it "#{output_path}fast_forward_without_automatic_rebase.json" do
        expect(recording.dig('graphql', 'mergeChecks', 'data', 'project', 'mergeRequest', 'mergeabilityChecks'))
          .to include(a_hash_including('identifier' => 'NEED_REBASE', 'status' => 'FAILED'))
      end
    end
  end

  context 'when the source branch is in a fork' do
    let(:project) { create_widget_project("fork-#{role}") }
    let(:viewer) { create(:user, :with_namespace) }
    let(:merge_params) { {} }
    let(:merge_request) do
      create_widget_merge_request(project, merge_params: merge_params).tap do |mr|
        mr.update!(source_project: fork_project(project, nil, repository: true))
      end
    end

    before do
      project.add_member(viewer, role)
    end

    context 'when the viewer is a maintainer' do
      let(:role) { :maintainer }

      it "#{output_path}fork_maintainer.json" do
        expect(merge_widget_permissions).to include('removeSourceBranch' => false)
        expect(merge_check_permissions).to include('canMerge' => true)
      end
    end

    context 'when the viewer is a developer who cannot merge into the target branch' do
      let(:role) { :developer }
      let(:merge_params) { { 'force_remove_source_branch' => '1' } }

      before do
        create(:protected_branch, :maintainers_can_merge, project: project, name: 'master')
      end

      it "#{output_path}fork_developer.json" do
        expect(merge_check_permissions).to include('canMerge' => false)
        expect(merge_widget_permissions).to include('removeSourceBranch' => false)
        expect(recording.dig('graphql', 'mergeWidget', 'data', 'project', 'mergeRequest', 'forceRemoveSourceBranch'))
          .to be(true)
      end
    end
  end

  context 'when the merge request is merged' do
    let(:project) { create_widget_project('merged') }
    let(:merge_request) do
      create_widget_merge_request(project, :merged, merge_commit_sha: '7975be0116940bf2ad4321f79d02a55c5f7779aa')
    end

    let(:response) do
      recording = widget_recording(merge_request, viewer)
      get project_merge_request_path(project, merge_request)
      modal = Nokogiri::HTML(integration_session.response.body).at_css('.js-cherry-pick-commit-modal')

      recording.merge(cherryPickModal: modal.to_html, refs: get_json(modal['data-branches-endpoint'])).to_json
    end

    it "#{output_path}merged.json" do
      expect(recording.dig('widget', 'current_user')).to include('can_cherry_pick_on_current_merge_request' => true)
      expect(recording['cherryPickModal']).to include('data-branch="master"')
      expect(recording.dig('refs', 'Branches')).to include('master', 'feature')
    end
  end

  context 'when the merge is in progress' do
    let(:merge_request) { create_widget_merge_request(create_widget_project('merging'), :locked) }

    it "#{output_path}merging.json" do
      expect(recording['cachedWidget']).to include('merge_ongoing' => true)
    end
  end

  context 'when a signed-out visitor cannot see the pipeline' do
    let_it_be(:public_group) { create(:group, :public, path: 'merge-request-widget-public') }
    let(:project) do
      create(:project, :repository, :public, group: public_group, path: 'widget-hidden-pipeline', maintainers: user,
        public_builds: false)
    end

    let(:merge_request) { create_widget_merge_request(project) }
    let(:viewer) { nil }

    before do
      create_head_pipeline(merge_request, status: :success)
    end

    it "#{output_path}signed_out_hidden_pipeline.json" do
      expect(merge_request.reload.head_pipeline).to be_present
      expect(recording['widget']).to include('has_ci' => true)
      expect(recording.dig('graphql', 'mergeWidget', 'data', 'project', 'mergeRequest', 'headPipeline')).to be_nil
      expect(merge_check_permissions).to include('canMerge' => false)
    end
  end

  context 'when the pipeline has reports' do
    let(:project) { create_widget_project("reports-#{state}") }
    let(:merge_request) { create_widget_merge_request(project) }
    let(:head_pipeline) { create_head_pipeline(merge_request, status: :success) }

    def create_exposed_artifacts_build(pipeline)
      create(:ci_build, :success, :artifacts, pipeline: pipeline,
        options: { artifacts: { expose_as: 'the artifact', paths: ['ci_artifacts.txt'] } })
    end

    context 'when the exposed artifacts have been parsed', :use_clean_rails_memory_store_caching do
      let(:state) { 'exposed-artifacts' }

      before do
        create_exposed_artifacts_build(head_pipeline)
        cache_report(merge_request, Ci::GenerateExposedArtifactsReportService)
      end

      it "#{output_path}exposed_artifacts.json" do
        expect(recording['exposedArtifacts']).to contain_exactly(a_hash_including('text' => 'the artifact'))
      end
    end

    context 'when the JUnit XML is corrupted', :use_clean_rails_memory_store_caching do
      let(:state) { 'corrupted-junit' }

      before do
        create(:ci_job_artifact, :junit_with_corrupted_data, job: create(:ci_build, :success, pipeline: head_pipeline))
        cache_report(merge_request, Ci::CompareTestReportsService)
      end

      it "#{output_path}corrupted_test_report.json" do
        expect(recording['testReports']['suites']).to contain_exactly(a_hash_including('status' => 'error'))
      end
    end

    context 'when the test report has failures', :use_clean_rails_memory_store_caching do
      let(:state) { 'failures' }

      before do
        create(:ci_job_artifact, :junit, job: create(:ci_build, :success, pipeline: head_pipeline))
        cache_report(merge_request, Ci::CompareTestReportsService)
      end

      it "#{output_path}test_report_failures.json" do
        expect(recording['testReports']['summary']).to include('total' => 4, 'failed' => 2)
      end
    end
  end
end
