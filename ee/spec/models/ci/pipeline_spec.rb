# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::Pipeline, feature_category: :continuous_integration do
  include Ci::SourcePipelineHelpers
  include ProjectForksHelper
  using RSpec::Parameterized::TableSyntax

  let(:user) { create(:user) }
  let_it_be(:project) { create(:project, :repository) }

  let_it_be_with_refind(:pipeline) do
    create(:ci_pipeline, status: :created, project: project)
  end

  describe 'associations' do
    it { is_expected.to have_many(:security_scans).class_name('Security::Scan') }
    it { is_expected.to have_many(:security_findings).through(:security_scans).class_name('Security::Finding').source(:findings) }
    it { is_expected.to have_many(:downstream_bridges) }
    it { is_expected.to have_one(:dast_profiles_pipeline).class_name('Dast::ProfilesPipeline').with_foreign_key(:ci_pipeline_id) }
    it { is_expected.to have_one(:dast_profile).class_name('Dast::Profile').through(:dast_profiles_pipeline) }

    it 'has many duo_workflow_links of WorkflowPipeline keyed by pipeline_id' do
      is_expected.to have_many(:duo_workflow_links).class_name('::Ai::DuoWorkflows::WorkflowPipeline')
        .with_foreign_key(:pipeline_id).inverse_of(:pipeline)
    end

    it { is_expected.to have_many(:linked_duo_workflows).through(:duo_workflow_links).source(:workflow) }
  end

  describe '.failure_reasons' do
    it 'contains failure reasons about exceeded limits' do
      expect(described_class.failure_reasons)
        .to include 'size_limit_exceeded'
    end
  end

  describe '.latest_completed_or_manual_pipeline_ids_per_source', feature_category: :security_policy_management do
    let_it_be(:push_pipeline_1) { create(:ci_pipeline, :success, project: project, source: Enums::Ci::Pipeline.sources[:push], sha: 'sha') }
    let_it_be(:web_pipeline) { create(:ci_pipeline, :blocked, project: project, source: Enums::Ci::Pipeline.sources[:web], sha: 'sha') }
    let_it_be(:merge_request_pipeline_1) { create(:ci_pipeline, :failed, project: project, source: Enums::Ci::Pipeline.sources[:merge_request_event], sha: 'sha') }
    let_it_be(:security_policy_pipeline) { create(:ci_pipeline, :success, project: project, source: Enums::Ci::Pipeline.sources[:security_orchestration_policy], sha: 'sha') }

    let_it_be(:push_pipeline_2) { create(:ci_pipeline, :success, project: project, source: Enums::Ci::Pipeline.sources[:push], sha: 'sha') }
    let_it_be(:merge_request_pipeline_2) { create(:ci_pipeline, :success, project: project, source: Enums::Ci::Pipeline.sources[:merge_request_event], sha: 'sha') }
    let_it_be(:web_pipeline_with_different_sha) { create(:ci_pipeline, :success, project: project, source: Enums::Ci::Pipeline.sources[:web], sha: 'sha2') }

    it 'returns expected pipeline ids' do
      expect(described_class.latest_completed_or_manual_pipeline_ids_per_source('sha'))
        .to contain_exactly(web_pipeline, security_policy_pipeline, push_pipeline_2, merge_request_pipeline_2)
    end
  end

  describe '.without_other_merge_requests', feature_category: :security_policy_management do
    let_it_be(:merge_request) { create(:merge_request, source_project: project) }
    let_it_be(:other_merge_request) do
      create(:merge_request, source_project: project, source_branch: merge_request.source_branch,
        target_branch: 'improve/awesome')
    end

    let_it_be(:branch_pipeline) { create(:ci_pipeline, project: project) }
    let_it_be(:own_pipeline) { create(:ci_pipeline, project: project, merge_request: merge_request) }
    let_it_be(:other_pipeline) { create(:ci_pipeline, project: project, merge_request: other_merge_request) }

    it 'returns pipelines without a merge request or of the given merge request' do
      pipelines = described_class.id_in([branch_pipeline, own_pipeline, other_pipeline])

      expect(pipelines.without_other_merge_requests(merge_request.id)).to contain_exactly(branch_pipeline, own_pipeline)
    end
  end

  describe '.latest_limited_pipeline_ids_per_source', feature_category: :security_policy_management do
    let_it_be(:push_pipeline_1) { create(:ci_pipeline, :success, project: project, source: Enums::Ci::Pipeline.sources[:push], sha: 'sha') }
    let_it_be(:web_pipeline) { create(:ci_pipeline, :blocked, project: project, source: Enums::Ci::Pipeline.sources[:web], sha: 'sha') }
    let_it_be(:merge_request_pipeline_1) { create(:ci_pipeline, :failed, project: project, source: Enums::Ci::Pipeline.sources[:merge_request_event], sha: 'sha') }
    let_it_be(:security_policy_pipeline) { create(:ci_pipeline, :success, project: project, source: Enums::Ci::Pipeline.sources[:security_orchestration_policy], sha: 'sha') }

    let_it_be(:push_pipeline_2) { create(:ci_pipeline, :success, project: project, source: Enums::Ci::Pipeline.sources[:push], sha: 'sha') }
    let_it_be(:merge_request_pipeline_2) { create(:ci_pipeline, :success, project: project, source: Enums::Ci::Pipeline.sources[:merge_request_event], sha: 'sha') }
    let_it_be(:web_pipeline_with_different_sha) { create(:ci_pipeline, :success, project: project, source: Enums::Ci::Pipeline.sources[:web], sha: 'sha2') }

    let(:pipelines) { project.all_pipelines }

    it 'returns expected pipeline ids' do
      expect(described_class.latest_limited_pipeline_ids_per_source(pipelines, 'sha'))
        .to contain_exactly(web_pipeline, security_policy_pipeline, push_pipeline_2, merge_request_pipeline_2)
    end

    context 'when there are more pipelines than the limit' do
      let_it_be(:limit) { 5 }
      let_it_be(:extra_pipelines) do
        create_list(:ci_pipeline, 3, :success, project: project, source: Enums::Ci::Pipeline.sources[:schedule], sha: 'sha')
      end

      it 'limits the number of pipelines processed' do
        stub_const('::EE::Ci::Pipeline::LATEST_PIPELINES_LIMIT', limit)

        result = described_class.latest_limited_pipeline_ids_per_source(pipelines, 'sha')

        expect(result).to contain_exactly(extra_pipelines.last, merge_request_pipeline_2, push_pipeline_2)
      end
    end
  end

  describe '.recent_source_ids_in_window', feature_category: :vulnerability_management do
    subject(:ids) { described_class.recent_source_ids_in_window(window_project, :duo_workflow, limit: 2) }

    let_it_be(:window_project) { create(:project) }
    let_it_be(:old_workload) { create(:ci_pipeline, project: window_project, source: :duo_workflow) }
    let_it_be(:workloads) { create_list(:ci_pipeline, 2, project: window_project, source: :duo_workflow) }
    let_it_be(:push_pipeline) { create(:ci_pipeline, project: window_project, source: :push) }

    it 'returns the newest ids of the source, up to the limit' do
      expect(ids).to eq(workloads.reverse.map(&:id))
    end

    it 'only looks through the newest pipelines of the window' do
      stub_const('::EE::Ci::Pipeline::RECENT_SOURCE_IDS_WINDOW', 2)

      expect(ids).to eq([workloads.last.id])
    end

    it 'only looks up pipelines in the recent CI partitions' do
      allow(Ci::Partition).to receive(:recent_ids).and_return([old_workload.partition_id + 1])

      expect(ids).to be_empty
    end
  end

  describe '#has_self_or_descendant_report_type?' do
    let(:pipeline) { create(:ci_pipeline, :success, project: project) }

    shared_examples 'EE self or descendant report type lookup' do
      it 'returns the same result as has_self_or_descendant_reports? for every report type' do
        create(:ee_ci_job_artifact, :container_scanning, job: create(:ci_build, pipeline: pipeline))
        child_pipeline = create(:ci_pipeline, :success, project: project, partition_id: 101, child_of: pipeline)
        create(:ee_ci_job_artifact, :browser_performance, job: create(:ci_build, pipeline: child_pipeline))

        report_types = Enums::Ci::JobArtifact.report_file_types.keys.union(EE::Ci::JobArtifact::EE_REPORT_FILE_TYPES.keys)

        expected = report_types.index_with do |report_type|
          described_class.find(pipeline.id).has_self_or_descendant_reports?(Ci::JobArtifact.of_report_type(report_type))
        end

        expect(expected.values_at(:container_scanning, :browser_performance)).to all(be(true))
        expect(expected.values_at(:metrics, :dast)).to all(be(false))
        expect(report_types.index_with { |report_type| pipeline.has_self_or_descendant_report_type?(report_type) })
          .to eq(expected)
      end
    end

    it_behaves_like 'EE self or descendant report type lookup'

    context 'when ci_pipeline_report_file_types_single_query is disabled' do
      before do
        stub_feature_flags(ci_pipeline_report_file_types_single_query: false)
      end

      it_behaves_like 'EE self or descendant report type lookup'
    end
  end

  describe '#batch_lookup_report_artifact_for_file_type' do
    shared_examples '#batch_lookup_report_artifact_for_file_type' do |file_type, license|
      context 'when feature is available' do
        before do
          stub_licensed_features("#{license}": true)
        end

        it "returns the #{file_type} artifact" do
          expect(pipeline.batch_lookup_report_artifact_for_file_type(file_type)).to eq(pipeline.job_artifacts.sample)
        end
      end

      context 'when feature is not available' do
        before do
          stub_licensed_features("#{license}": false)
        end

        it "doesn't return the #{file_type} artifact" do
          expect(pipeline.batch_lookup_report_artifact_for_file_type(file_type)).to be_nil
        end
      end
    end

    context 'with security report artifact' do
      let_it_be_with_reload(:pipeline) { create(:ee_ci_pipeline, :with_dependency_scanning_report, project: project) }

      include_examples '#batch_lookup_report_artifact_for_file_type', :dependency_scanning, :dependency_scanning
    end

    context 'with license scanning artifact' do
      let_it_be_with_reload(:pipeline) { create(:ee_ci_pipeline, :with_license_scanning_report, project: project) }

      include_examples '#batch_lookup_report_artifact_for_file_type', :license_scanning, :license_scanning
    end

    context 'with browser performance artifact' do
      let_it_be_with_reload(:pipeline) { create(:ee_ci_pipeline, :with_browser_performance_report, project: project) }

      include_examples '#batch_lookup_report_artifact_for_file_type', :browser_performance, :merge_request_performance_metrics
    end

    context 'with load performance artifact' do
      let_it_be_with_reload(:pipeline) { create(:ee_ci_pipeline, :with_load_performance_report, project: project) }

      include_examples '#batch_lookup_report_artifact_for_file_type', :load_performance, :merge_request_performance_metrics
    end
  end

  describe '#security_reports' do
    subject { pipeline.security_reports }

    before do
      stub_licensed_features(sast: true, dependency_scanning: true, container_scanning: true, cluster_image_scanning: true)
    end

    context 'when pipeline has multiple builds with security reports' do
      let(:build_sast_1) { create(:ci_build, :success, name: 'sast_1', pipeline: pipeline, project: project) }
      let(:build_sast_2) { create(:ci_build, :success, name: 'sast_2', pipeline: pipeline, project: project) }
      let(:build_ds_1) { create(:ci_build, :success, name: 'ds_1', pipeline: pipeline, project: project) }
      let(:build_ds_2) { create(:ci_build, :success, name: 'ds_2', pipeline: pipeline, project: project) }
      let(:build_cs_1) { create(:ci_build, :success, name: 'cs_1', pipeline: pipeline, project: project) }
      let(:build_cs_2) { create(:ci_build, :success, name: 'cs_2', pipeline: pipeline, project: project) }
      let(:build_cis_1) { create(:ci_build, :success, name: 'cis_1', pipeline: pipeline, project: project) }
      let(:build_cis_2) { create(:ci_build, :success, name: 'cis_2', pipeline: pipeline, project: project) }
      let!(:sast1_artifact) { create(:ee_ci_job_artifact, :sast, job: build_sast_1, project: project) }
      let!(:sast2_artifact) { create(:ee_ci_job_artifact, :sast, job: build_sast_2, project: project) }
      let!(:ds1_artifact) { create(:ee_ci_job_artifact, :dependency_scanning, job: build_ds_1, project: project) }
      let!(:ds2_artifact) { create(:ee_ci_job_artifact, :dependency_scanning, job: build_ds_2, project: project) }
      let!(:cs1_artifact) { create(:ee_ci_job_artifact, :container_scanning, job: build_cs_1, project: project) }
      let!(:cs2_artifact) { create(:ee_ci_job_artifact, :container_scanning, job: build_cs_2, project: project) }
      let!(:cis1_artifact) { create(:ee_ci_job_artifact, :cluster_image_scanning, job: build_cis_1, project: project) }
      let!(:cis2_artifact) { create(:ee_ci_job_artifact, :cluster_image_scanning, job: build_cis_2, project: project) }

      it 'assigns pipeline to the reports' do
        expect(subject.pipeline).to eq(pipeline)
        expect(subject.reports.values.map(&:pipeline).uniq).to contain_exactly(pipeline)
      end

      it 'returns security reports with collected data grouped as expected' do
        expect(subject.reports.keys).to contain_exactly('sast', 'dependency_scanning', 'container_scanning', 'cluster_image_scanning')

        # for each of report categories, we have merged 2 reports with the same data (fixture)
        expect(subject.get_report('sast', sast1_artifact).findings.size).to eq(5)
        expect(subject.get_report('dependency_scanning', ds1_artifact).findings.size).to eq(4)
        expect(subject.get_report('container_scanning', cs1_artifact).findings.size).to eq(8)
        expect(subject.get_report('cluster_image_scanning', cis1_artifact).findings.size).to eq(2)
      end

      context 'when builds are retried' do
        let(:build_sast_1) { create(:ci_build, :retried, name: 'sast_1', pipeline: pipeline, project: project) }

        it 'does not take retried builds into account' do
          expect(subject.get_report('sast', sast1_artifact).findings.size).to eq(5)
          expect(subject.get_report('dependency_scanning', ds1_artifact).findings.size).to eq(4)
          expect(subject.get_report('container_scanning', cs1_artifact).findings.size).to eq(8)
          expect(subject.get_report('cluster_image_scanning', cis1_artifact).findings.size).to eq(2)
        end
      end

      context 'when the `report_types` parameter is provided' do
        subject(:filtered_report_types) { pipeline.security_reports(report_types: %w[sast]).reports.values.map(&:type).uniq }

        it 'returns only the reports which are requested' do
          expect(filtered_report_types).to eq(%w[sast])
        end
      end

      context 'when pipeline is a child pipeline' do
        let_it_be(:parent_pipeline) { create(:ci_pipeline, project: project) }
        let_it_be(:pipeline) do
          create(:ci_pipeline, child_of: parent_pipeline, status: :created, project: project)
        end

        let(:parent_reports) { parent_pipeline.security_reports.reports }

        it 'the reports should be accessible from the parent pipeline', :aggregate_failures do
          expect(parent_reports.keys).to match_array(subject.reports.keys)
          expect(parent_reports).not_to be_empty
        end
      end
    end

    context 'when pipeline does not have any builds with security reports' do
      it 'returns empty security reports' do
        expect(subject.reports).to eq({})
      end
    end
  end

  describe '::Security::StoreScansWorker' do
    shared_examples_for 'storing the security scans' do |transition|
      subject(:transition_pipeline) { pipeline.update!(status_event: transition) }

      before do
        allow(::Security::StoreScansWorker).to receive(:perform_async)
        allow(pipeline).to receive(:can_store_security_reports?).and_return(can_store_security_reports)
      end

      context 'when the security scans can be stored for the pipeline' do
        let(:can_store_security_reports) { true }

        it 'does not schedule store security scans job' do
          transition_pipeline

          expect(::Security::StoreScansWorker).not_to have_received(:perform_async)
        end
      end

      context 'when the security scans can not be stored for the pipeline' do
        let(:can_store_security_reports) { false }

        it 'does not schedule store security scans job' do
          transition_pipeline

          expect(::Security::StoreScansWorker).not_to have_received(:perform_async)
        end
      end
    end

    shared_examples_for 'completed statuses scans are stored' do
      context 'when pipeline is succeeded' do
        it_behaves_like 'storing the security scans', :succeed
      end

      context 'when pipeline is dropped' do
        it_behaves_like 'storing the security scans', :drop
      end

      context 'when pipeline is skipped' do
        it_behaves_like 'storing the security scans', :skip
      end

      context 'when pipeline is canceled' do
        it_behaves_like 'storing the security scans', :cancel
      end
    end

    it_behaves_like 'completed statuses scans are stored'

    context 'when pipeline is blocked' do
      it_behaves_like 'storing the security scans', :block
    end
  end

  describe '::Security::UnenforceablePolicyRulesPipelineNotificationWorker' do
    shared_examples_for 'notification for unenforceable policy rules' do |transition|
      subject(:transition_pipeline) { pipeline.update!(status_event: transition) }

      before do
        allow(::Security::UnenforceablePolicyRulesPipelineNotificationWorker).to receive(:perform_async)
      end

      it 'schedules notification job for unenforceable policies' do
        transition_pipeline

        expect(::Security::UnenforceablePolicyRulesPipelineNotificationWorker).to have_received(:perform_async).with(pipeline.id)
      end
    end

    context 'when pipeline is succeeded' do
      it_behaves_like 'notification for unenforceable policy rules', :succeed
    end

    context 'when pipeline is dropped' do
      it_behaves_like 'notification for unenforceable policy rules', :drop
    end

    context 'when pipeline is skipped' do
      it_behaves_like 'notification for unenforceable policy rules', :skip
    end

    context 'when pipeline is canceled' do
      it_behaves_like 'notification for unenforceable policy rules', :cancel
    end

    context 'when pipeline is blocked' do
      it_behaves_like 'notification for unenforceable policy rules', :block
    end
  end

  describe '#metrics_report' do
    subject { pipeline.metrics_report }

    before do
      stub_licensed_features(metrics_reports: true)
    end

    context 'when pipeline has multiple builds with metrics reports' do
      before do
        create(:ee_ci_build, :success, :metrics, pipeline: pipeline, project: project)
      end

      it 'returns a metrics report with collected data' do
        expect(subject.metrics.count).to eq(2)
      end
    end

    context 'when pipeline has multiple builds with metrics reports that are retried' do
      before do
        create_list(:ee_ci_build, 2, :retried, :success, :metrics, pipeline: pipeline, project: project)
      end

      it 'does not take retried builds into account' do
        expect(subject.metrics).to be_empty
      end
    end

    context 'when pipeline does not have any builds with metrics reports' do
      it 'returns an empty metrics report' do
        expect(subject.metrics).to be_empty
      end
    end

    context 'when a child pipeline has metrics reports' do
      let_it_be(:child_pipeline) { create(:ee_ci_pipeline, :with_metrics_report, child_of: pipeline) }

      it 'returns the metrics report of the child pipeline' do
        expect(subject.metrics.count).to eq(2)
      end

      context 'when the parent pipeline has metrics reports' do
        before do
          create(:ee_ci_build, :success, :metrics_alternate, pipeline: pipeline, project: project)
        end

        it 'returns the combined metrics report of both pipelines' do
          expect(subject.metrics.count).to eq(3)
        end
      end

      context 'when the child pipeline is a nested pipeline' do
        let_it_be(:nested_child_pipeline) do
          create(:ee_ci_pipeline, :with_metrics_alternate_report, child_of: child_pipeline)
        end

        it 'returns the combined metrics of all child pipelines' do
          expect(subject.metrics.count).to eq(3)
        end
      end
    end
  end

  shared_examples 'loads the pipeline once for all builds' do |trait|
    let_it_be(:public_project) { create(:project, :public) }
    let_it_be(:report_pipeline) { create(:ci_pipeline, project: public_project) }
    let_it_be(:developer) { create(:user, developer_of: public_project) }

    before do
      create(:ee_ci_build, :success, trait, pipeline: report_pipeline, project: public_project)
    end

    it 'does not load the pipeline once per build when checking access' do
      pipeline_queries = -> do
        ActiveRecord::QueryRecorder.new { accessible_reports(described_class.find(report_pipeline.id)) }
          .log.grep(/FROM "p_ci_pipelines"/).size
      end

      control = pipeline_queries.call

      create_list(:ee_ci_build, 2, :success, trait, pipeline: report_pipeline, project: public_project)

      expect(pipeline_queries.call).to eq(control)
    end
  end

  describe '#accessible_metrics_reports' do
    it_behaves_like 'loads the pipeline once for all builds', :metrics do
      def accessible_reports(pipeline)
        pipeline.accessible_metrics_reports(developer)
      end
    end
  end

  describe '#accessible_sbom_reports' do
    it_behaves_like 'loads the pipeline once for all builds', :cyclonedx do
      def accessible_reports(pipeline)
        pipeline.accessible_sbom_reports(developer, self_and_project_descendants: true)
      end
    end
  end

  describe '#sbom_reports' do
    subject { pipeline.sbom_reports }

    context 'when pipeline has a build with sbom reports' do
      it 'returns a list of sbom reports belonging to the artifact' do
        create(:ee_ci_build, :success, :cyclonedx, pipeline: pipeline, project: project)

        expect(subject.reports.count).to eq(4)
      end
    end

    context 'when pipeline has multiple builds with sbom reports' do
      it 'returns a list of sbom reports belonging to the artifact' do
        create(:ee_ci_build, :success, :cyclonedx, pipeline: pipeline, project: project)
        create(:ee_ci_build, :success, :cyclonedx, pipeline: pipeline, project: project)

        expect(subject.reports.count).to eq(8)
      end
    end

    context 'when pipeline does not have any builds with sbom reports' do
      it 'returns an empty reports list' do
        expect(subject.reports).to be_empty
      end
    end

    context 'when pipeline has children with sbom reports' do
      let_it_be(:child_pipeline) do
        create(:ci_pipeline, child_of: pipeline, status: :created, project: project)
      end

      let_it_be(:build_sbom) { create(:ee_ci_build, :success, :cyclonedx, pipeline: child_pipeline, project: project) }

      subject { pipeline.sbom_reports(self_and_project_descendants: true) }

      it 'the sbom should be accessible from the pipeline', :aggregate_failures do
        expect(subject.reports.count).to eq(4)
      end
    end
  end

  describe '#sbom_report_build_ids_in_self_and_project_descendants' do
    let_it_be(:pipeline) { create(:ci_pipeline, project: project) }
    let_it_be(:child_pipeline) { create(:ci_pipeline, child_of: pipeline, project: project) }
    let_it_be(:child_build) { create(:ee_ci_build, :success, :cyclonedx, pipeline: child_pipeline, project: project) }
    let_it_be(:parent_build) { create(:ee_ci_build, :success, :cyclonedx, pipeline: pipeline, project: project) }

    before_all do
      create(:ee_ci_build, :success, :cyclonedx, :retried, pipeline: pipeline, project: project)
      create(:ci_build, :success, pipeline: pipeline, project: project)
    end

    it 'returns the sorted ids of the latest sbom builds across the hierarchy' do
      expect(pipeline.sbom_report_build_ids_in_self_and_project_descendants)
        .to eq([child_build.id, parent_build.id])
    end
  end

  describe 'state machine transitions' do
    context 'for Ci::SyncReportsToReportApprovalRulesWorker' do
      let(:pipeline) { create(:ci_pipeline, status: from_status) }

      shared_examples 'schedules worker' do
        Ci::HasStatus::ACTIVE_STATUSES.each do |status|
          context "when transitioning from #{status}" do
            let(:from_status) { status }

            it 'schedules Ci::SyncReportsToReportApprovalRulesWorker for the pipeline' do
              expect(Ci::SyncReportsToReportApprovalRulesWorker).to receive(:perform_async).with(pipeline.id)

              transition_pipeline
            end
          end
        end
      end

      context 'on pipeline complete' do
        subject(:transition_pipeline) { pipeline.succeed }

        it_behaves_like 'schedules worker'
      end

      context 'on pipeline manual' do
        subject(:transition_pipeline) { pipeline.block }

        it_behaves_like 'schedules worker'
      end
    end

    context 'when pipeline has downstream bridges' do
      before_all do
        pipeline.downstream_bridges << create(:ci_bridge)
      end

      context "when transitioning to success" do
        it 'schedules the pipeline bridge worker' do
          expect(::Ci::PipelineBridgeStatusWorker).to receive(:perform_async).with(pipeline.id)

          pipeline.succeed!
        end
      end

      context 'when transitioning to blocked' do
        it 'schedules the pipeline bridge worker' do
          expect(::Ci::PipelineBridgeStatusWorker).to receive(:perform_async).with(pipeline.id)

          pipeline.block!
        end
      end
    end

    context 'when pipeline project has downstream subscriptions' do
      let(:downstream_project) { create(:project) }
      let(:project) { create(:project, :public) }
      let(:pipeline) { create(:ci_pipeline, project: project) }

      context 'when pipeline runs on a tag' do
        before do
          create(:ci_subscriptions_project, downstream_project: downstream_project, upstream_project: project)
          pipeline.update!(tag: true)
        end

        context 'when feature is not available' do
          before do
            stub_licensed_features(ci_project_subscriptions: false)
          end

          it 'does not schedule the trigger downstream subscriptions worker' do
            expect(::Ci::TriggerDownstreamSubscriptionsWorker).not_to receive(:perform_async)

            pipeline.succeed!
          end
        end

        context 'when feature is available' do
          before do
            stub_licensed_features(ci_project_subscriptions: true)
          end

          it 'schedules the trigger downstream subscriptions worker' do
            expect(::Ci::TriggerDownstreamSubscriptionsWorker).to receive(:perform_async)

            pipeline.succeed!
          end
        end
      end
    end

    context 'for security status update workers on pipeline finish' do
      let(:pipeline) { create(:ci_pipeline, project: project, status: from_status, ref: branch) }

      shared_examples 'schedules security status update worker' do
        Ci::HasStatus::ACTIVE_STATUSES.each do |status|
          context "when transitioning from #{status}" do
            let(:from_status) { status }

            it 'schedules Security::PipelineAnalyzersStatusUpdateWorker for the pipeline' do
              expect(Security::PipelineAnalyzersStatusUpdateWorker).to receive(:perform_async).with(pipeline.id)

              transition_pipeline
            end
          end
        end
      end

      shared_examples 'only schedules scan profile status update worker' do
        let(:from_status) { Ci::HasStatus::ACTIVE_STATUSES.last }

        before do
          stub_licensed_features(security_scan_profiles: true)
        end

        it 'schedules only Security::ScanProfileStatus::UpdateWorker', :aggregate_failures do
          expect(Security::PipelineAnalyzersStatusUpdateWorker).not_to receive(:perform_async)
          expect(Security::ScanProfileStatus::UpdateWorker).to receive(:perform_async).with(pipeline.id)

          transition_pipeline
        end
      end

      shared_examples 'does not schedule scan profile status update worker' do
        let(:from_status) { Ci::HasStatus::ACTIVE_STATUSES.last }

        before do
          stub_licensed_features(security_dashboard: true, security_scan_profiles: true)
        end

        it 'does not schedule Security::ScanProfileStatus::UpdateWorker' do
          expect(Security::ScanProfileStatus::UpdateWorker).not_to receive(:perform_async)

          transition_pipeline
        end
      end

      context 'on default branch' do
        let(:branch) { 'master' }

        context 'when the pipeline can store security reports' do
          before do
            allow(pipeline).to receive(:can_store_security_reports?).and_return(true)
          end

          context 'on pipeline success' do
            subject(:transition_pipeline) { pipeline.succeed }

            it_behaves_like 'only schedules scan profile status update worker'
          end

          context 'on pipeline failed' do
            subject(:transition_pipeline) { pipeline.drop }

            it_behaves_like 'only schedules scan profile status update worker'
          end

          context 'on pipeline cancelled' do
            subject(:transition_pipeline) { pipeline.cancel }

            it_behaves_like 'only schedules scan profile status update worker'
          end
        end

        context 'when the pipeline can store no security reports' do
          before do
            stub_licensed_features(security_dashboard: true)
            allow(pipeline).to receive(:can_store_security_reports?).and_return(false)
          end

          context 'on pipeline success' do
            subject(:transition_pipeline) { pipeline.succeed }

            it_behaves_like 'schedules security status update worker'
          end

          context 'on pipeline failed' do
            subject(:transition_pipeline) { pipeline.drop }

            it_behaves_like 'schedules security status update worker'
          end

          context 'on pipeline cancelled' do
            subject(:transition_pipeline) { pipeline.cancel }

            it_behaves_like 'schedules security status update worker'
          end
        end

        context 'when gating on licenses' do
          let(:from_status) { Ci::HasStatus::ACTIVE_STATUSES.last }

          subject(:transition_pipeline) { pipeline.succeed }

          before do
            allow(pipeline).to receive(:can_store_security_reports?).and_return(false)
          end

          context 'when security_dashboard is not licensed' do
            before do
              stub_licensed_features(security_dashboard: false)
            end

            it 'does not schedule Security::PipelineAnalyzersStatusUpdateWorker' do
              expect(Security::PipelineAnalyzersStatusUpdateWorker).not_to receive(:perform_async)

              transition_pipeline
            end
          end

          context 'when both features are licensed' do
            before do
              stub_licensed_features(security_dashboard: true, security_scan_profiles: true)
            end

            it 'schedules both workers', :aggregate_failures do
              expect(Security::PipelineAnalyzersStatusUpdateWorker).to receive(:perform_async).with(pipeline.id)
              expect(Security::ScanProfileStatus::UpdateWorker).to receive(:perform_async).with(pipeline.id)

              transition_pipeline
            end
          end

          context 'when security_scan_profiles is not licensed' do
            before do
              stub_licensed_features(security_scan_profiles: false)
            end

            it 'does not schedule Security::ScanProfileStatus::UpdateWorker' do
              expect(Security::ScanProfileStatus::UpdateWorker).not_to receive(:perform_async)

              transition_pipeline
            end
          end
        end
      end

      context 'on non-default branch' do
        let(:from_status) { Ci::HasStatus::ACTIVE_STATUSES[-1] }
        let(:branch) { 'feature' }

        context 'on pipeline success' do
          subject(:transition_pipeline) { pipeline.succeed }

          it 'does not schedule security status update worker' do
            expect(Security::PipelineAnalyzersStatusUpdateWorker).not_to receive(:perform_async).with(pipeline.id)

            transition_pipeline
          end
        end

        context 'on pipeline failed' do
          subject(:transition_pipeline) { pipeline.drop }

          it 'does not schedule security status update worker' do
            expect(Security::PipelineAnalyzersStatusUpdateWorker).not_to receive(:perform_async).with(pipeline.id)

            transition_pipeline
          end
        end

        context 'on pipeline cancelled' do
          subject(:transition_pipeline) { pipeline.cancel }

          it 'does not schedule security status update worker' do
            expect(Security::PipelineAnalyzersStatusUpdateWorker).not_to receive(:perform_async).with(pipeline.id)

            transition_pipeline
          end
        end
      end

      context 'when the pipeline is a business logic security scan of a merge request' do
        let_it_be(:group) { create(:group) }
        let_it_be(:project) { create(:project, :repository, group: group) }

        let(:pipeline) do
          create(:ee_ci_pipeline, :duo_workflow_workload, project: project, status: from_status,
            ref: 'refs/workloads/abc123', sha: 'a' * 40)
        end

        subject(:transition_pipeline) { pipeline.succeed }

        before do
          stub_licensed_features(security_dashboard: true)
          allow(pipeline).to receive(:can_store_security_reports?).and_return(false)
        end

        context 'when the project has a business logic scan profile attached' do
          before_all do
            create(:security_scan_profile, namespace: group, scan_type: :business_logic, projects: [project])
          end

          it_behaves_like 'only schedules scan profile status update worker'

          context 'when the pipeline is a workload with another source' do
            let(:pipeline) do
              create(:ee_ci_pipeline, :duo_workflow_workload, project: project, status: from_status,
                ref: 'refs/workloads/abc123', sha: 'a' * 40, source: :dependency_management_security_update)
            end

            it_behaves_like 'does not schedule scan profile status update worker'
          end

          context 'when the pipeline is not a workload and runs on a feature branch' do
            let(:pipeline) { create(:ci_pipeline, project: project, status: from_status, ref: 'feature') }

            it_behaves_like 'does not schedule scan profile status update worker'
          end
        end

        context 'when the project has no flow-backed scan profile attached' do
          it_behaves_like 'does not schedule scan profile status update worker'
        end
      end
    end

    context 'for Security::Policies::SkipPipelinesAuditWorker' do
      let(:build) { create(:ci_pipeline, project: project, status: from_status) }
      let(:from_status) { Ci::HasStatus::ACTIVE_STATUSES[-1] }

      context 'on pipeline skipped' do
        subject(:transition_pipeline) { pipeline.skip }

        it 'enqueue SkipPipelinesAuditWorker' do
          expect(Security::Policies::SkipPipelinesAuditWorker).to receive(:perform_async).with(pipeline.id)

          transition_pipeline
        end
      end
    end

    context 'for Security::Policies::FailedPipelinesAuditWorker' do
      let(:source) { :push }
      let(:pipeline) { create(:ci_pipeline, project: project, status: from_status, source: source) }
      let(:from_status) { Ci::HasStatus::ACTIVE_STATUSES[-1] }

      context 'on pipeline failed' do
        subject(:transition_pipeline) { pipeline.drop }

        shared_examples 'does not enqueue FailedPipelinesAuditWorker' do
          specify do
            expect(Security::Policies::FailedPipelinesAuditWorker).not_to receive(:perform_async).with(pipeline.id)

            transition_pipeline
          end
        end

        shared_examples 'enqueues FailedPipelinesAuditWorker' do
          specify do
            expect(Security::Policies::FailedPipelinesAuditWorker).to receive(:perform_async).with(pipeline.id)

            transition_pipeline
          end
        end

        context 'when the pipeline was not created by a security policy' do
          let(:source) { :web }

          context 'when the pipeline has no builds created by security policies' do
            it_behaves_like 'does not enqueue FailedPipelinesAuditWorker'
          end

          context 'when the pipeline has builds created by security policies' do
            let!(:build) { create(:ci_build, pipeline: pipeline, project: project) }
            let!(:build_source) { create(:ci_build_source, job: build, source: 'scan_execution_policy') }

            it_behaves_like 'enqueues FailedPipelinesAuditWorker'
          end
        end

        context 'when the pipeline was created by a security policy' do
          let(:source) { :security_orchestration_policy }

          it_behaves_like 'enqueues FailedPipelinesAuditWorker'
        end

        context 'when the pipeline has errors messages' do
          context 'when the errors are not related to security policies' do
            let!(:error_message) { create(:ci_pipeline_message, pipeline: pipeline, content: 'error', severity: :error) }

            it_behaves_like 'does not enqueue FailedPipelinesAuditWorker'
          end

          context 'when the errors are related to security policies' do
            let(:security_policies_error_message) { 'Pipeline execution policy error: Cyclic dependencies detected when enforcing policies. Ensure stages across the project and policies are aligned.' }
            let!(:error_message) { create(:ci_pipeline_message, pipeline: pipeline, content: security_policies_error_message, severity: :error) }

            it_behaves_like 'enqueues FailedPipelinesAuditWorker'
          end
        end
      end
    end
  end

  describe '#latest_merged_result_pipeline?' do
    subject { pipeline.latest_merged_result_pipeline? }

    let(:args) { {} }

    context 'when pipeline is merge request pipeline' do
      let_it_be(:merge_request) { create(:merge_request, :with_merge_request_pipeline) }
      let_it_be_with_reload(:pipeline) { merge_request.all_pipelines.first }

      it { is_expected.to be_truthy }

      context 'when source sha is outdated' do
        before do
          pipeline.source_sha = merge_request.diff_base_sha
        end

        it { is_expected.to be_falsy }
      end

      context 'when target sha is outdated' do
        before do
          pipeline.target_sha = 'old-sha'
        end

        it { is_expected.to be_falsy }
      end
    end

    context 'when pipeline is not merge request pipeline' do
      let(:pipeline) { build(:ci_pipeline) }

      it { is_expected.to be_falsy }
    end
  end

  describe '#retryable?' do
    subject { pipeline.retryable? }

    let(:pipeline) { merge_request.all_pipelines.last }
    let!(:build) { create(:ci_build, :canceled, pipeline: pipeline) }

    context 'with pipeline for merged results' do
      let(:merge_request) { create(:merge_request, :with_merge_request_pipeline) }

      it { is_expected.to be true }
    end

    context 'with running merge train pipeline' do
      let(:merge_request) { create(:merge_request, :with_pending_merge_train_pipeline) }

      it { is_expected.to be true }
    end

    context 'with merge train pipeline' do
      let(:merge_request) { create(:merge_request, :with_failed_merge_train_pipeline) }

      it { is_expected.to be false }
    end
  end

  describe '#merge_train_pipeline?' do
    subject { pipeline.merge_train_pipeline? }

    let!(:pipeline) do
      create(:ci_pipeline, source: :merge_request_event, merge_request: merge_request, ref: ref, target_sha: 'xxx')
    end

    let(:merge_request) { create(:merge_request) }
    let(:ref) { 'refs/merge-requests/1/train' }

    it { is_expected.to be_truthy }

    context 'when ref is merge ref' do
      let(:ref) { 'refs/merge-requests/1/merge' }

      it { is_expected.to be_falsy }
    end
  end

  describe '#completed_merge_train_pipeline?' do
    subject { pipeline.completed_merge_train_pipeline? }

    let(:pipeline) { merge_request.all_pipelines.order(:id).last }

    context 'with completed merge train pipeline' do
      let(:merge_request) { create(:merge_request, :with_failed_merge_train_pipeline) }

      it { is_expected.to be true }
    end

    context 'with running merge train pipeline' do
      let(:merge_request) { create(:merge_request, :with_pending_merge_train_pipeline) }

      it { is_expected.to be false }
    end

    context 'with completed pipeline for merged results' do
      let(:merge_request) { create(:merge_request, :with_merge_request_pipeline) }

      before do
        pipeline.update!(status: 'failed')
      end

      it { is_expected.to be false }
    end
  end

  describe '#merge_request_event_type' do
    subject { pipeline.merge_request_event_type }

    let(:pipeline) { merge_request.all_pipelines.last }

    context 'when pipeline is merge train pipeline' do
      let(:merge_request) { create(:merge_request, :with_pending_merge_train_pipeline) }

      it { is_expected.to eq(:merge_train) }
    end

    context 'when pipeline is merge request pipeline' do
      let(:merge_request) { create(:merge_request, :with_merge_request_pipeline) }

      it { is_expected.to eq(:merged_result) }
    end

    context 'when pipeline is detached merge request pipeline' do
      let(:merge_request) { create(:merge_request, :with_detached_merge_request_pipeline) }

      it { is_expected.to eq(:detached) }
    end
  end

  describe '#latest_failed_security_builds' do
    let(:sast_build) { create(:ee_ci_build, :sast, :failed, pipeline: pipeline) }
    let(:dast_build) { create(:ee_ci_build, :sast, pipeline: pipeline) }
    let(:retried_sast_build) { create(:ee_ci_build, :sast, :failed, :retried, pipeline: pipeline) }
    let(:expected_builds) { [sast_build] }

    before do
      allow_next_instance_of(::Security::SecurityJobsFinder) do |finder|
        allow(finder).to receive(:execute).and_return([sast_build, dast_build, retried_sast_build])
      end
    end

    subject { pipeline.latest_failed_security_builds }

    it { is_expected.to match_array(expected_builds) }
  end

  describe "#license_scan_completed?" do
    where(:pipeline_status, :build_types, :expected_status) do
      [
        [:blocked, [:container_scanning], false],
        [:blocked, [:cluster_image_scanning], false],
        [:blocked, [:license_scan_v2_1, :container_scanning], true],
        [:blocked, [:license_scan_v2_1], true],
        [:blocked, [], false],
        [:failed, [:container_scanning], false],
        [:failed, [:cluster_image_scanning], false],
        [:failed, [:license_scan_v2_1, :container_scanning], true],
        [:failed, [:license_scan_v2_1], true],
        [:failed, [], false],
        [:running, [:container_scanning], false],
        [:running, [:cluster_image_scanning], false],
        [:running, [:license_scan_v2_1, :container_scanning], true],
        [:running, [:license_scan_v2_1], true],
        [:running, [], false],
        [:success, [:container_scanning], false],
        [:success, [:cluster_image_scanning], false],
        [:success, [:license_scan_v2_1, :container_scanning], true],
        [:success, [:license_scan_v2_1], true],
        [:success, [], false]
      ]
    end

    with_them do
      subject { pipeline.license_scan_completed? }

      let(:pipeline) { create(:ci_pipeline, pipeline_status, builds: builds) }
      let(:builds) { build_types.map { |build_type| create(:ee_ci_build, build_type) } }

      specify { expect(subject).to eq(expected_status) }
    end
  end

  describe '#can_store_security_reports?', feature_category: :vulnerability_management do
    subject { pipeline.can_store_security_reports? }

    let(:pipeline) { create(:ci_pipeline, status: :created, project: project) }

    before do
      pipeline.succeed!
    end

    context 'when the security reports can not be stored for the project' do
      before do
        allow(project).to receive(:can_store_security_reports?).and_return(false)
      end

      context 'when the pipeline does not have security reports' do
        it { is_expected.to be_falsy }
      end

      context 'when the pipeline has security reports' do
        before do
          create(:ee_ci_build, :sast, pipeline: pipeline, project: project)
        end

        it { is_expected.to be_falsy }
      end
    end

    context 'when the security reports can be stored for the project' do
      before do
        allow(project).to receive(:can_store_security_reports?).and_return(true)
      end

      context 'when the pipeline does not have security reports' do
        it { is_expected.to be_falsy }
      end

      context 'when the pipeline has security reports' do
        before do
          stage = create(:ci_stage)
          create(:ee_ci_build, :sast, pipeline: pipeline, project: project, ci_stage: stage)
        end

        it { is_expected.to be_truthy }

        context 'when the pipeline is blocked by manual jobs' do
          before do
            pipeline.block!
          end

          it { is_expected.to be_truthy }
        end
      end

      context 'when the pipeline has cyclonedx reports that can generate security reports' do
        before do
          create(:ee_ci_build, :cyclonedx, pipeline: pipeline, project: project, ci_stage: create(:ci_stage))
        end

        it { is_expected.to be_truthy }
      end
    end
  end

  describe '#tracked_context_ref', feature_category: :vulnerability_management do
    subject { pipeline.tracked_context_ref }

    context 'with a branch pipeline' do
      let(:pipeline) { build_stubbed(:ci_pipeline, project: project, ref: 'feature') }

      it { is_expected.to eq('feature') }
    end

    context 'with a tag pipeline' do
      let(:pipeline) { build_stubbed(:ci_pipeline, :tag, project: project, ref: 'v1.0.0') }

      it { is_expected.to eq('v1.0.0') }
    end

    context 'with a detached merge request pipeline' do
      let(:merge_request) do
        create(:merge_request, source_project: project, source_branch: 'feature', target_branch: 'master')
      end

      let(:pipeline) do
        create(:ci_pipeline, :detached_merge_request_pipeline, project: project, merge_request: merge_request)
      end

      it { is_expected.to eq('feature') }
    end

    context 'with a merged result pipeline' do
      let(:merge_request) do
        create(:merge_request, source_project: project, source_branch: 'feature', target_branch: 'master')
      end

      let(:pipeline) do
        create(:ci_pipeline, :merged_result_pipeline, project: project, merge_request: merge_request)
      end

      it { is_expected.to eq('feature') }
    end

    context 'when the merge request source branch is the default branch' do
      let(:merge_request) do
        create(:merge_request,
          source_project: project,
          source_branch: project.default_branch,
          target_branch: 'feature')
      end

      let(:pipeline) do
        create(:ci_pipeline, :detached_merge_request_pipeline, project: project, merge_request: merge_request)
      end

      it 'falls back to the pipeline ref so the default branch context is left alone' do
        is_expected.to eq(merge_request.ref_path)
      end
    end

    context 'when the merge request comes from a fork and runs in the target project' do
      let_it_be(:forked_project) { fork_project(project, nil, repository: true) }

      let(:merge_request) do
        create(:merge_request,
          source_project: forked_project,
          source_branch: 'feature',
          target_project: project,
          target_branch: 'master')
      end

      let(:pipeline) do
        create(:ci_pipeline, :detached_merge_request_pipeline, project: project, merge_request: merge_request)
      end

      it 'falls back to the pipeline ref because the source branch is in another repository' do
        is_expected.to eq(merge_request.ref_path)
      end
    end
  end

  describe '#has_depdency_scanning_reports?', feature_category: :security_policy_management do
    let_it_be(:pipeline) do
      create(:ee_ci_pipeline, :success, :with_dependency_scanning_report)
    end

    subject(:has_dependency_scanning_reports?) { pipeline.has_dependency_scanning_reports? }

    it { is_expected.to be_truthy }

    context 'when the pipeline does not have dependency scanning reports' do
      let_it_be(:pipeline) do
        create(:ee_ci_pipeline, :success)
      end

      it { is_expected.to be_falsey }
    end
  end

  describe '#can_ingest_sbom_reports?' do
    let(:ingest_sbom_reports_available) { true }

    subject { pipeline.can_ingest_sbom_reports? }

    before do
      allow(project.namespace).to receive(:ingest_sbom_reports_available?).and_return(ingest_sbom_reports_available)
    end

    context 'when pipeline has sbom_reports' do
      let_it_be(:pipeline) { create(:ee_ci_pipeline, :with_cyclonedx_report, project: project) }

      context 'when sbom report ingestion is available' do
        it { is_expected.to be true }
      end

      context 'when sbom report ingestion is not available' do
        let(:ingest_sbom_reports_available) { false }

        it { is_expected.to be false }
      end
    end

    context 'when pipeline does not have sbom_reports' do
      context 'when sbom report ingestion is available' do
        it { is_expected.to be false }
      end

      context 'when sbom report ingestion is not available' do
        let(:ingest_sbom_reports_available) { false }

        it { is_expected.to be false }
      end
    end
  end

  describe '#opened_merge_requests_with_head_sha' do
    let_it_be(:non_head_sha) { OpenSSL::Digest.hexdigest('SHA256', 'foo') }
    let_it_be(:merge_request) do
      create(:merge_request, :opened, source_project: project, source_branch: 'feature', target_branch: 'master')
    end

    let_it_be(:other_merge_request) do
      create(:merge_request, :opened, source_project: project, source_branch: 'feature', target_branch: 'merge-test')
    end

    let_it_be(:closed_merge_request) do
      create(:merge_request, :closed, source_project: project, source_branch: 'feature', target_branch: 'merged-target')
    end

    before_all do
      create(:merge_request_diff_commit,
        merge_request_diff: merge_request.merge_request_diff,
        sha: non_head_sha,
        relative_order: 5
      )
    end

    subject(:opened_merge_requests_with_head_sha) { pipeline.opened_merge_requests_with_head_sha }

    context 'when the pipeline ran for head_sha' do
      let(:pipeline) { create(:ci_pipeline, project: project, ref: 'feature', sha: merge_request.diff_head_sha) }

      it { is_expected.to contain_exactly(merge_request, other_merge_request) }
    end

    context 'when the pipeline did not run for head_sha' do
      let(:pipeline) { create(:ci_pipeline, project: project, ref: 'feature', sha: non_head_sha) }

      it { is_expected.to be_empty }
    end

    context 'when the pipeline source_sha matches the head_sha' do
      let(:pipeline) do
        create(:ci_pipeline, project: project, ref: 'feature', sha: non_head_sha,
          source_sha: merge_request.diff_head_sha)
      end

      # Only merged results pipelines set source_sha, so this branch pipeline is synthetic
      it { is_expected.to contain_exactly(merge_request, other_merge_request) }
    end

    context 'when there are multiple opened merge requests' do
      let!(:pipeline1) do
        create(:ci_pipeline, project: project, ref: 'feature',
          sha: non_head_sha, source_sha: merge_request.diff_head_sha)
      end

      let!(:pipeline2) do
        create(:ci_pipeline, project: project, ref: 'feature',
          sha: non_head_sha, source_sha: merge_request.diff_head_sha)
      end

      it 'does not issue N+1 queries' do
        query_recorder = ActiveRecord::QueryRecorder.new { pipeline1.opened_merge_requests_with_head_sha.to_a }
        extra_merge_request = create(:merge_request, :opened,
          source_project: project, source_branch: 'feature', target_branch: 'extra-target')
        create(:merge_request_diff_commit,
          merge_request_diff: extra_merge_request.merge_request_diff,
          sha: non_head_sha,
          relative_order: 6
        )

        expect { pipeline2.opened_merge_requests_with_head_sha.to_a }
          .not_to exceed_query_limit(query_recorder)
      end
    end

    context 'when the latest merge request diff has no commits' do
      let_it_be(:empty_diff_head_sha) { OpenSSL::Digest.hexdigest('SHA1', 'empty-diff') }
      let_it_be(:empty_merge_request) { create_merge_request_with_empty_diff(:opened, target_branch: 'master') }
      let_it_be(:other_sha_merge_request) do
        create_merge_request_with_empty_diff(:opened, target_branch: 'merge-test', head_sha: non_head_sha)
      end

      let_it_be(:closed_empty_merge_request) do
        create_merge_request_with_empty_diff(:closed, target_branch: 'merged-target')
      end

      let_it_be(:merged_empty_merge_request) do
        create_merge_request_with_empty_diff(:merged, target_branch: 'feature')
      end

      def create_merge_request_with_empty_diff(
        state, target_branch:, source_project: project, head_sha: empty_diff_head_sha)
        create(:merge_request, :skip_diff_creation, state, source_project: source_project, target_project: project,
          source_branch: 'empty-diff', target_branch: target_branch).tap do |merge_request|
          # importing skips loading commits from the repository, leaving the diff without commits
          diff = create(:merge_request_diff, merge_request: merge_request, importing: true, state: :empty,
            commits_count: 0, head_commit_sha: head_sha)
          merge_request.update_column(:latest_merge_request_diff_id, diff.id)
        end
      end

      context 'with a branch pipeline for the head sha' do
        let(:pipeline) { create(:ci_pipeline, project: project, ref: 'empty-diff', sha: empty_diff_head_sha) }

        it { is_expected.to contain_exactly(empty_merge_request) }
      end

      context 'with a merge request pipeline' do
        let(:pipeline) do
          create(:ci_pipeline, :detached_merge_request_pipeline, merge_request: empty_merge_request,
            sha: empty_diff_head_sha)
        end

        it { is_expected.to contain_exactly(empty_merge_request) }
      end

      context 'with a branch pipeline in a fork' do
        # reload drops the fork network cached on the shared project by the earlier fork context
        let_it_be(:forked_project) { fork_project(project.reload, nil, repository: true) }
        let_it_be(:fork_merge_request) do
          create_merge_request_with_empty_diff(:opened, target_branch: 'fork-target', source_project: forked_project)
        end

        let(:pipeline) { create(:ci_pipeline, project: forked_project, ref: 'empty-diff', sha: empty_diff_head_sha) }

        it 'returns the fork merge request with its target project preloaded', :aggregate_failures do
          expect(opened_merge_requests_with_head_sha).to contain_exactly(fork_merge_request)
          expect(opened_merge_requests_with_head_sha.first.association(:target_project)).to be_loaded
        end
      end
    end
  end

  describe '#has_all_security_policies_reports?', feature_category: :security_policy_management do
    subject { pipeline.has_all_security_policies_reports? }

    let(:pipeline) { build(:ci_pipeline, status: :created, project: project) }

    before do
      allow(pipeline).to receive_messages(can_store_security_reports?: can_store_security_reports, can_ingest_sbom_reports?: can_ingest_sbom_reports)
    end

    where(:can_store_security_reports, :can_ingest_sbom_reports, :result) do
      [
        [true, true, true],
        [true, false, false],
        [false, true, false],
        [false, false, false]
      ]
    end

    with_them do
      it { is_expected.to eq(result) }
    end
  end

  describe '#security_findings_partition_number' do
    let(:active_partition_number) { 555 }

    subject { pipeline.security_findings_partition_number }

    before do
      allow(Security::Finding).to receive(:active_partition_number).and_return(active_partition_number)
    end

    context 'when the pipeline already has associated `security_scans`' do
      let(:scans_partition_number) { 20 }

      before do
        create(:security_scan, findings_partition_number: scans_partition_number, pipeline: pipeline)
      end

      it { is_expected.to eq(scans_partition_number) }
    end

    context 'when the pipeline does not have associated `security_scans`' do
      it { is_expected.to eq(active_partition_number) }
    end
  end

  describe '#security_scans_created_at', :freeze_time do
    subject(:security_scans_created_at) { pipeline.security_scans_created_at }

    context 'when there is a security scan for the pipeline' do
      let!(:existing_scan) { create(:security_scan, pipeline: pipeline, created_at: 3.days.ago) }

      it 'returns the `created_at` value of the existing scan' do
        expect(security_scans_created_at).to eq(3.days.ago)
      end
    end

    context 'when there is no security scan for the pipeline' do
      it 'returns the current time' do
        expect(security_scans_created_at).to eq(Time.zone.now)
      end
    end
  end

  describe '#has_security_findings_in_self_and_descendants?' do
    subject { pipeline.has_security_findings_in_self_and_descendants? }

    let_it_be(:child_pipeline) { create(:ci_pipeline, project: project, source: :parent_pipeline) }

    before_all do
      create_source_pipeline(pipeline, child_pipeline)
    end

    context 'when a child_pipeline has security_findings' do
      before do
        create(:security_finding,
          scan: create(:security_scan, status: :succeeded, project: project, pipeline: child_pipeline)
        )
      end

      it { is_expected.to be_truthy }
    end

    context 'when a child_pipeline does not have security_findings' do
      it { is_expected.to be_falsey }
    end
  end

  describe '#needs_touch?' do
    subject { pipeline.needs_touch? }

    context 'when pipeline was updated less than 5 minutes ago' do
      before do
        pipeline.updated_at = 4.minutes.ago
      end

      it { is_expected.to be(false) }
    end

    context 'when pipeline was updated more than 5 minutes ago' do
      before do
        pipeline.updated_at = 6.minutes.ago
      end

      it { is_expected.to be(true) }
    end
  end

  describe '#has_security_report_ingestion_warnings?' do
    subject { pipeline.has_security_report_ingestion_warnings? }

    context 'when there are no associated security scans with warnings' do
      it { is_expected.to be_falsey }
    end

    context 'when there is an associated security scan with warnings' do
      before do
        create(:security_scan, :with_warning, pipeline: pipeline)
      end

      it { is_expected.to be_truthy }
    end
  end

  describe '#has_security_report_ingestion_errors?' do
    subject { pipeline.has_security_report_ingestion_errors? }

    context 'when there are no associated security scans with errors' do
      it { is_expected.to be_falsey }
    end

    context 'when there is an associated security scan with errors' do
      before do
        create(:security_scan, :with_error, pipeline: pipeline)
      end

      it { is_expected.to be_truthy }
    end
  end

  describe '#has_sbom_report_ingestion_errors?' do
    subject { pipeline.has_sbom_report_ingestion_errors? }

    context 'when there are no ingestion errors' do
      it { is_expected.to be_falsey }
    end

    context 'when there are ingestion errors' do
      before do
        pipeline.set_sbom_report_ingestion_errors([{ message: "Invalid report", help_link: nil }])
      end

      it { is_expected.to be_truthy }
    end
  end

  describe '#set_sbom_report_ingestion_errors', :clean_gitlab_redis_shared_state do
    subject(:set_errors) { pipeline.set_sbom_report_ingestion_errors(sbom_errors) }

    context 'when sbom_errors is blank' do
      let(:sbom_errors) { [] }

      it 'does not write to Redis' do
        Gitlab::Redis::SharedState.with do |redis|
          expect(redis).not_to receive(:set)
        end

        set_errors
      end
    end

    context 'when sbom_errors is nil' do
      let(:sbom_errors) { nil }

      it 'does not write to Redis' do
        Gitlab::Redis::SharedState.with do |redis|
          expect(redis).not_to receive(:set)
        end

        set_errors
      end
    end

    context 'with hash errors (message + help_link format)' do
      let(:sbom_errors) do
        [
          { message: 'Error 1', help_link: 'path/to/help' },
          { message: 'Error 2', help_link: nil }
        ]
      end

      let(:expected_normalized) do
        [
          [{ "message" => 'Error 1', "help_link" => 'path/to/help' }],
          [{ "message" => 'Error 2', "help_link" => nil }]
        ]
      end

      it 'sends correct properties to Redis' do
        Gitlab::Redis::SharedState.with do |redis|
          expect(redis).to receive(:set).with(
            "sbom_report_ingestion_errors/#{pipeline.id}",
            expected_normalized.to_json,
            ex: 15.days.to_i
          )
        end

        set_errors
      end

      it 'persists the normalized errors' do
        set_errors

        expect(pipeline.sbom_report_ingestion_errors).to eq(expected_normalized)
      end
    end

    context 'with array-of-strings errors (IngestReportsService format)' do
      let(:sbom_errors) do
        [
          ['Report parsing failed'],
          ['Unsupported schema version']
        ]
      end

      let(:expected_normalized) do
        [
          [{ "message" => 'Report parsing failed', "help_link" => nil }],
          [{ "message" => 'Unsupported schema version', "help_link" => nil }]
        ]
      end

      it 'normalizes array errors to hash format' do
        set_errors

        expect(pipeline.sbom_report_ingestion_errors).to eq(expected_normalized)
      end
    end

    context 'when error messages exceed the maximum length' do
      let(:long_message) { 'a' * 1200 }
      let(:sbom_errors) do
        [
          { message: long_message, help_link: 'path/to/help' },
          [long_message],
          long_message
        ]
      end

      it 'truncates each message to 1024 characters' do
        set_errors

        errors = pipeline.sbom_report_ingestion_errors

        expect(errors.size).to eq(3)
        expect(errors.flatten).to all(satisfy { |e| e['message'].length == 1024 })
      end
    end

    context 'with mixed error formats' do
      let(:sbom_errors) do
        [
          { message: 'Hash error', help_link: 'path/to/help' },
          ['Array string error'],
          'Plain string error'
        ]
      end

      it 'normalizes all formats to hash format' do
        set_errors

        errors = pipeline.sbom_report_ingestion_errors
        expect(errors.size).to eq(3)
        expect(errors[0].first).to eq({ "message" => 'Hash error', "help_link" => 'path/to/help' })
        expect(errors[1].first).to eq({ "message" => 'Array string error', "help_link" => nil })
        expect(errors[2].first).to eq({ "message" => 'Plain string error', "help_link" => nil })
      end
    end

    context 'when appending to existing errors' do
      let(:existing_errors) do
        [
          { message: 'Existing error 1', help_link: nil },
          { message: 'Existing error 2', help_link: nil }
        ]
      end

      let(:sbom_errors) do
        [
          { message: 'New error 1', help_link: 'path/to/help' },
          ['New array error']
        ]
      end

      before do
        pipeline.set_sbom_report_ingestion_errors(existing_errors)
      end

      it 'appends new errors to existing errors preserving order' do
        set_errors

        errors = pipeline.sbom_report_ingestion_errors
        expect(errors.size).to eq(4)
        expect(errors.map { |e| e.first["message"] }).to eq(
          ['Existing error 1', 'Existing error 2', 'New error 1', 'New array error']
        )
      end
    end

    context 'when combined errors exceed 10' do
      let(:existing_errors) { Array.new(8) { |i| { message: "Existing error #{i + 1}", help_link: nil } } }
      let(:sbom_errors) { Array.new(5) { |i| { message: "New error #{i + 1}", help_link: nil } } }

      before do
        pipeline.set_sbom_report_ingestion_errors(existing_errors)
      end

      it 'limits total errors to 10' do
        set_errors

        errors = pipeline.sbom_report_ingestion_errors
        expect(errors.size).to eq(10)
        expect(errors.last.first["message"]).to eq('New error 2')
      end
    end

    context 'when new errors alone exceed 10' do
      let(:sbom_errors) { Array.new(15) { |i| { message: "Error #{i + 1}", help_link: nil } } }

      it 'limits errors to 10' do
        set_errors

        errors = pipeline.sbom_report_ingestion_errors
        expect(errors.size).to eq(10)
        expect(errors.last.first["message"]).to eq('Error 10')
      end
    end

    context 'when existing errors are already at limit' do
      let(:existing_errors) { Array.new(10) { |i| { message: "Existing error #{i + 1}", help_link: nil } } }
      let(:sbom_errors) { [{ message: 'New error that should not appear', help_link: nil }] }

      before do
        pipeline.set_sbom_report_ingestion_errors(existing_errors)
      end

      it 'does not add errors beyond the limit' do
        set_errors

        errors = pipeline.sbom_report_ingestion_errors
        expect(errors.size).to eq(10)
        expect(errors.map { |e| e.first["message"] }).not_to include('New error that should not appear')
      end
    end

    context 'with legacy string errors already in Redis' do
      let(:sbom_errors) { [{ message: 'New error', help_link: 'path/to/help' }] }

      before do
        key = "sbom_report_ingestion_errors/#{pipeline.id}"
        ::Gitlab::Redis::SharedState.with { |r| r.set(key, [['Legacy error']].to_json, ex: 15.days.to_i) }
      end

      it 'preserves legacy errors and appends new normalized ones' do
        set_errors

        errors = pipeline.sbom_report_ingestion_errors
        expect(errors.first).to eq(['Legacy error'])
        expect(errors.last.first).to eq({ "message" => 'New error', "help_link" => 'path/to/help' })
      end
    end
  end

  describe '#sbom_report_ingestion_errors', :clean_gitlab_redis_shared_state do
    subject { pipeline.sbom_report_ingestion_errors }

    context 'when there is no record on Redis' do
      it { is_expected.to be_nil }
    end

    context 'when there is a record on Redis' do
      let(:sbom_errors) { [{ message: 'Invalid report', help_link: nil }] }

      before do
        pipeline.set_sbom_report_ingestion_errors(sbom_errors)
      end

      it 'returns array of arrays with normalized error hashes with string keys' do
        expect(subject).to eq([[{ "message" => 'Invalid report', "help_link" => nil }]])
      end
    end
  end

  describe '#total_ci_minutes_consumed', feature_category: :hosted_runners do
    let(:pipeline_consumption) do
      instance_double(::Gitlab::Ci::Minutes::PipelineConsumption, amount: 26)
    end

    before do
      allow(::Gitlab::Ci::Minutes::PipelineConsumption)
        .to receive(:new)
        .with(pipeline)
        .and_return(pipeline_consumption)
    end

    it "returns calculated ci_minutes" do
      expect(pipeline.total_ci_minutes_consumed).to eq(26)
    end
  end

  describe '#security_scan_types' do
    before do
      create(:security_scan, pipeline: pipeline, scan_type: scan_type)
    end

    let(:scan_type) { 'dast' }

    it 'returns security_scan_types' do
      expect(pipeline.security_scan_types).to match_array([scan_type])
    end
  end

  describe '#all_security_jobs_complete?' do
    let_it_be_with_reload(:pipeline) { create(:ci_pipeline, project: project) }

    subject(:all_security_jobs_complete) { pipeline.all_security_jobs_complete? }

    def create_child_pipeline_build(*traits)
      child_pipeline = create(:ci_pipeline, project: project)

      create_source_pipeline(pipeline, child_pipeline)

      create(:ee_ci_build, *traits, pipeline: child_pipeline, project: project)
    end

    context 'when the pipeline has no builds' do
      it { is_expected.to be(true) }
    end

    context 'when all security jobs are finished' do
      before do
        create(:ee_ci_build, :success, :sast, pipeline: pipeline, project: project)
        create(:ee_ci_build, :failed, :dependency_scanning, pipeline: pipeline, project: project)
      end

      it { is_expected.to be(true) }
    end

    context 'when a security job is still running' do
      before do
        create(:ee_ci_build, :success, :sast, pipeline: pipeline, project: project)
        create(:ee_ci_build, :running, :dependency_scanning, pipeline: pipeline, project: project)
      end

      it { is_expected.to be(false) }
    end

    context 'when a security job has not started yet' do
      before do
        create(:ee_ci_build, :created, :sast, pipeline: pipeline, project: project)
      end

      it { is_expected.to be(false) }
    end

    context 'when only non-security jobs are still running' do
      before do
        create(:ee_ci_build, :success, :sast, pipeline: pipeline, project: project)
        create(:ci_build, :running, pipeline: pipeline, project: project)
      end

      it { is_expected.to be(true) }
    end

    context 'when a manual security job is waiting' do
      before do
        create(:ee_ci_build, :manual, :sast, pipeline: pipeline, project: project)
      end

      it { is_expected.to be(true) }
    end

    context 'when a retried security job is still running' do
      before do
        create(:ee_ci_build, :running, :sast, :retried, pipeline: pipeline, project: project)
        create(:ee_ci_build, :success, :sast, pipeline: pipeline, project: project)
      end

      it { is_expected.to be(true) }
    end

    context 'when a security job in a child pipeline is still running' do
      before do
        create(:ee_ci_build, :success, :sast, pipeline: pipeline, project: project)
        create_child_pipeline_build(:running, :sast)
      end

      it { is_expected.to be(false) }
    end

    context 'when all security jobs in child pipelines are finished' do
      before do
        create_child_pipeline_build(:success, :sast)
        create_child_pipeline_build(:running)
      end

      it { is_expected.to be(true) }
    end

    it 'does not load job definitions of finished builds' do
      create(:ee_ci_build, :success, :sast, pipeline: pipeline, project: project)

      control = ActiveRecord::QueryRecorder.new { pipeline.reload.all_security_jobs_complete? }

      create_list(:ee_ci_build, 3, :success, :sast, pipeline: pipeline, project: project)

      expect { pipeline.reload.all_security_jobs_complete? }.not_to exceed_query_limit(control)
    end

    it 'does not query the job definition of each unfinished build separately' do
      create(:ee_ci_build, :success, :sast, pipeline: pipeline, project: project)
      create(:ci_build, :running, pipeline: pipeline, project: project)

      control = ActiveRecord::QueryRecorder.new { pipeline.reload.all_security_jobs_complete? }

      create_list(:ci_build, 3, :running, pipeline: pipeline, project: project)

      expect { pipeline.reload.all_security_jobs_complete? }.not_to exceed_query_limit(control)
    end
  end

  describe '#security_reports_ready_for_ingestion?' do
    let_it_be(:pipeline) { create(:ci_pipeline, project: project) }
    let(:sast_build) do
      create(:ee_ci_build, :success, :sast, pipeline: pipeline, project: project)
    end

    subject(:ready_for_ingestion) do
      pipeline.security_reports_ready_for_ingestion?
    end

    before do
      sast_build&.security_scans&.update_all(status: :succeeded)
    end

    def create_child_pipeline_build(status:, trait: nil, **extra_attributes)
      child_pipeline = create(:ci_pipeline, project: project)

      create_source_pipeline(pipeline, child_pipeline)

      traits = [:ee_ci_build, status]
      traits << trait if trait.present?

      create(
        *traits,
        pipeline: child_pipeline,
        project: project,
        **extra_attributes
      )
    end

    context 'when all report-producing jobs are complete' do
      before do
        sast_build

        create(:ee_ci_build, :success, :cyclonedx, pipeline: pipeline, project: project)
      end

      it { is_expected.to be_truthy }
    end

    context 'when a report-producing build is still running' do
      before do
        create(:ee_ci_build, :running, :sast, pipeline: pipeline, project: project)
      end

      it { is_expected.to be_falsey }
    end

    context 'when non-report jobs are still running' do
      before do
        sast_build

        create(:ci_build, :running, pipeline: pipeline, project: project)
      end

      it { is_expected.to be_truthy }
    end

    context 'when a security-configured job never started' do
      before do
        sast_build

        create(:ee_ci_build, :created, :sast, pipeline: pipeline, project: project)
      end

      it 'does not block ingestion readiness' do
        expect(ready_for_ingestion).to be_truthy
      end
    end

    context 'when there are zero security jobs' do
      let(:sast_build) { nil }

      it 'is ready for ingestion' do
        expect(ready_for_ingestion).to be_truthy
      end
    end

    context 'when a report-producing build is incomplete in a child pipeline' do
      before do
        sast_build

        create_child_pipeline_build(
          status: :running,
          options: {
            artifacts: {
              reports: {
                cyclonedx: ['gl-sbom.cdx.json']
              }
            }
          }
        )
      end

      it { is_expected.to be_falsey }
    end

    context 'when all report-producing builds are complete across the hierarchy' do
      before do
        sast_build

        create_child_pipeline_build(status: :success, trait: :cyclonedx)
      end

      it { is_expected.to be_truthy }
    end

    context 'when scans are still processing' do
      before do
        sast_build.security_scans.update_all(status: :preparing)
      end

      it { is_expected.to be_falsey }
    end

    context 'when a scan is still processing in a child pipeline' do
      let(:sast_build) { nil }

      before do
        child_build = create_child_pipeline_build(status: :success, trait: :sast)
        child_build.security_scans.update_all(status: :preparing)
      end

      it { is_expected.to be_falsey }
    end

    context 'when scans finished processing' do
      it { is_expected.to be_truthy }
    end

    context 'when scan types are provided' do
      subject(:ready_for_ingestion) do
        pipeline.security_reports_ready_for_ingestion?([:sast])
      end

      before do
        sast_build.security_scans.update_all(status: :preparing)
      end

      it { is_expected.to be_falsey }
    end
  end

  describe ".self_and_descendant_security_scans" do
    it 'returns the security scan from the parent and each child pipeline' do
      parent_pipeline = create(:ee_ci_pipeline, :success, project: project)
      pipeline_1 = create(:ee_ci_pipeline, :success, child_of: parent_pipeline, project: project)
      pipeline_2 = create(:ee_ci_pipeline, :success, child_of: parent_pipeline, project: project)
      parent_scan = create(:security_scan, pipeline: parent_pipeline)
      scan_1 = create(:security_scan, pipeline: pipeline_1)
      scan_2 = create(:security_scan, pipeline: pipeline_2)

      expect(parent_pipeline.self_and_descendant_security_scans).to match_array([parent_scan, scan_1, scan_2])
    end
  end

  describe "#merge_requests_as_base_pipeline" do
    let_it_be_with_reload(:merge_request) { create(:merge_request, :with_head_pipeline, source_project: project) }
    let_it_be(:base_pipeline) { create(:ee_ci_pipeline, :success, project: project, ref: merge_request.target_branch, sha: merge_request.diff_base_sha) }

    context 'when feature flag merge_requests_as_base_pipeline_without_cross_join is enabled' do
      before do
        stub_feature_flags(merge_requests_as_base_pipeline_without_cross_join: true)
      end

      it "returns merge requests whose `diff_base_sha` matches the pipeline's SHA" do
        expect(base_pipeline.merge_requests_as_base_pipeline).to eq([merge_request])
      end

      it "doesn't return merge requests whose `diff_base_sha` doesn't match the pipeline's SHA" do
        expect(merge_request.head_pipeline.merge_requests_as_base_pipeline).to be_empty
      end

      it 'returns only the opened merge requests whose latest diff is based on the SHA', :aggregate_failures do
        other_base = create(:merge_request, source_project: project, source_branch: 'feature_conflict', target_branch: 'markdown')
        other_base.update!(head_pipeline_id: merge_request.head_pipeline_id)
        closed = create(:merge_request, :closed, source_project: project, source_branch: 'improve/awesome', target_branch: merge_request.target_branch)
        closed.update!(head_pipeline_id: merge_request.head_pipeline_id)

        expect(closed.diff_base_sha).to eq(base_pipeline.sha)
        expect(base_pipeline.merge_requests_as_base_pipeline).to contain_exactly(merge_request)
      end

      it 'does not reference merge_requests in the diff-table statements', :aggregate_failures do
        recorder = ActiveRecord::QueryRecorder.new { base_pipeline.merge_requests_as_base_pipeline.to_a }

        diff_table_statements = recorder.log.grep(/"merge_request_diffs"/)

        expect(diff_table_statements).not_to be_empty
        expect(diff_table_statements.grep(/"merge_requests"/)).to be_empty
      end

      context 'when the candidate diff ids span more than one slice' do
        before do
          # The method reads the constant lexically from EE::Ci::Pipeline, not Ci::Pipeline.
          stub_const('EE::Ci::Pipeline::BASE_DIFF_LOOKUP_SLICE_SIZE', 1)
        end

        it 'returns the matching merge requests from every slice', :aggregate_failures do
          second = create(:merge_request, source_project: project, source_branch: 'improve/awesome', target_branch: merge_request.target_branch)
          second.update!(head_pipeline_id: merge_request.head_pipeline_id)

          merge_requests = nil
          recorder = ActiveRecord::QueryRecorder.new { merge_requests = base_pipeline.merge_requests_as_base_pipeline.to_a }

          expect(merge_requests).to contain_exactly(merge_request, second)
          expect(recorder.log.grep(/"merge_request_diffs"/).size).to eq(2)
        end
      end

      context 'when the merge request has no head pipeline' do
        before do
          merge_request.update!(head_pipeline_id: nil)
        end

        it 'returns no merge requests without reading merge_request_diffs', :aggregate_failures do
          merge_requests = nil
          recorder = ActiveRecord::QueryRecorder.new { merge_requests = base_pipeline.merge_requests_as_base_pipeline.to_a }

          expect(merge_requests).to be_empty
          expect(recorder.log.grep(/"merge_request_diffs"/)).to be_empty
        end
      end
    end

    context 'when feature flag merge_requests_as_base_pipeline_without_cross_join is disabled' do
      before do
        stub_feature_flags(merge_requests_as_base_pipeline_without_cross_join: false)
      end

      it "returns merge requests whose `diff_base_sha` matches the pipeline's SHA" do
        expect(base_pipeline.merge_requests_as_base_pipeline).to eq([merge_request])
      end

      it "doesn't return merge requests whose `diff_base_sha` doesn't match the pipeline's SHA" do
        expect(merge_request.head_pipeline.merge_requests_as_base_pipeline).to be_empty
      end

      it "doesn't return merge requests without a head pipeline" do
        merge_request.update!(head_pipeline_id: nil)

        expect(base_pipeline.merge_requests_as_base_pipeline).to be_empty
      end
    end
  end
end
