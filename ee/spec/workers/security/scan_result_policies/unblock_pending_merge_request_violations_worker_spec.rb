# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::UnblockPendingMergeRequestViolationsWorker, "#execute",
  feature_category: :security_policy_management, factory_default: :keep do
  include ProjectForksHelper

  let_it_be(:project) { create(:project, :repository) }
  let_it_be_with_reload(:merge_request) { create(:ee_merge_request, source_project: project) }
  let_it_be(:pipeline) do
    create(:ci_pipeline,
      status: :success,
      ref: merge_request.source_branch,
      head_pipeline_of: merge_request,
      project: project)
  end

  let(:feature_licensed) { true }

  let_it_be(:security_orchestration_policy_configuration) do
    create_default(:security_orchestration_policy_configuration)
  end

  let_it_be(:security_policy) { create_default(:security_policy) }

  let_it_be(:scan_result_policy_reads) { create_list(:scan_result_policy_read, 3, project: project) }
  let_it_be(:approval_project_scan_finding_rule) do
    create_project_rule(:scan_finding, scan_result_policy_reads.first)
  end

  let_it_be(:approval_project_license_scanning_rule) do
    create_project_rule(:license_scanning, scan_result_policy_reads.second)
  end

  let_it_be(:approval_project_any_merge_request_rule) do
    create_project_rule(:any_merge_request, scan_result_policy_reads.third)
  end

  let_it_be(:approval_policy_rule_scan_finding) { create(:approval_policy_rule, :scan_finding) }
  let_it_be(:approval_policy_rule_license_finding) { create(:approval_policy_rule, :license_finding) }
  let_it_be(:approval_policy_rule_any_merge_request) { create(:approval_policy_rule, :any_merge_request) }
  let(:approval_policy_rules) do
    [approval_policy_rule_scan_finding, approval_policy_rule_license_finding, approval_policy_rule_any_merge_request]
  end

  let!(:approval_merge_request_scan_finding_rule) do
    create_mr_rule(approval_project_scan_finding_rule, approval_policy_rule_scan_finding)
  end

  let!(:approval_merge_request_license_scanning_rule) do
    create_mr_rule(approval_project_license_scanning_rule, approval_policy_rule_license_finding)
  end

  let!(:approval_merge_request_any_merge_request_rule) do
    create_mr_rule(approval_project_any_merge_request_rule, approval_policy_rule_any_merge_request)
  end

  let!(:violations) do
    scan_result_policy_reads.zip(approval_policy_rules).each do |policy, approval_policy_rule|
      create(:scan_result_policy_violation, :running, project: project, merge_request: merge_request,
        scan_result_policy_read: policy, approval_policy_rule: approval_policy_rule)
    end
  end

  before do
    stub_licensed_features(security_orchestration_policies: feature_licensed)
  end

  subject(:perform) { described_class.new.perform(pipeline_id) }

  def timeout_count(**labels)
    Gitlab::Metrics.client.get(:gitlab_security_policies_approval_evaluation_skipped_total)&.get(labels).to_i
  end

  shared_examples_for 'does not count a timeout' do
    it 'does not increment the timeout counter', :prometheus do
      expect { perform }.not_to change {
        %w[scan_finding license_scanning any_merge_request].product(%w[true false]).sum do |report_type, pending|
          timeout_count(report_type: report_type, ingestion_pending: pending)
        end
      }
    end
  end

  shared_examples_for 'does not update merge request violations' do
    it 'does not unblock scan_result_policy_violations' do
      expect { perform }.not_to change { merge_request.running_scan_result_policy_violations.count }

      expect(merge_request.scan_result_policy_violations.reload).to all(be_running)
    end
  end

  shared_examples_for 'does not update merge request report_approver approvals' do
    it 'does not update approvals' do
      perform

      expect(merge_request.approval_rules.report_approver.reload).to all(have_attributes(approvals_required: 0))
    end
  end

  context 'with pipeline found' do
    let(:pipeline_id) { pipeline.id }

    it 'counts the skipped evaluation and records its latency', :prometheus do
      Ci::Pipeline.id_in(pipeline.id).update_all(finished_at: 20.minutes.ago)

      counter = -> { timeout_count(report_type: 'scan_finding', ingestion_pending: 'false') }
      histogram = Security::SecurityOrchestrationPolicies::ObserveHistogramsService
        .histogram(:gitlab_security_policies_approval_evaluation_latency_seconds)
      # Cumulative count of the 30 minute bucket, which a 20 minute latency falls into.
      skipped_samples = -> { histogram.get(result: 'skipped')[1800].to_i }

      expect { perform }.to change { counter.call }.by(1).and change { skipped_samples.call }.by(1)
    end

    describe 'timeout counter', :prometheus do
      it 'counts the timed out rules by report type', :aggregate_failures do
        expect { perform }
          .to change { timeout_count(report_type: 'scan_finding', ingestion_pending: 'false') }.by(1)
          .and change { timeout_count(report_type: 'license_scanning', ingestion_pending: 'false') }.by(1)
          .and change { timeout_count(report_type: 'any_merge_request', ingestion_pending: 'false') }.by(1)
          .and not_change { timeout_count(report_type: 'scan_finding', ingestion_pending: 'true') }
      end

      it 'counts the merge request once per report type, however many rules were skipped' do
        read = create(:scan_result_policy_read, project: project)
        policy_rule = create(:approval_policy_rule, :scan_finding)
        project_rule = create(:approval_project_rule, :scan_finding, name: 'Second scan finding rule',
          project: project, approvals_required: 1, scan_result_policy_read: read)
        create_mr_rule(project_rule, policy_rule)
        create(:scan_result_policy_violation, :running, project: project, merge_request: merge_request,
          scan_result_policy_read: read, approval_policy_rule: policy_rule)

        expect { perform }
          .to change { timeout_count(report_type: 'scan_finding', ingestion_pending: 'false') }.by(1)
      end

      it 'does not fail the job when the counter cannot be incremented' do
        allow_next_instance_of(described_class) do |worker|
          allow(worker).to receive(:timeout_counter).and_raise(StandardError, 'boom')
        end

        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(an_instance_of(StandardError), pipeline_id: pipeline.id)
        expect(Security::ScanResultPolicies::SyncMergeRequestApprovalsWorker)
          .to receive(:perform_async).with(pipeline.id, merge_request.id)

        expect { perform }.not_to raise_error
        expect(merge_request.running_scan_result_policy_violations.count).to eq(0)
      end

      context 'when security reports are not ingested yet' do
        before do
          Ci::Pipeline.id_in(pipeline.id).update_all(finished_at: 11.minutes.ago)
          allow(Security::Scan).to receive(:ingestion_pending?).and_return(true)
        end

        it 'labels the count as ingestion pending', :aggregate_failures do
          expect { perform }
            .to change { timeout_count(report_type: 'scan_finding', ingestion_pending: 'true') }.by(1)
            .and not_change { timeout_count(report_type: 'scan_finding', ingestion_pending: 'false') }
        end
      end
    end

    it 'unblocks running scan_result_policy_violations by marking them as skipped', :aggregate_failures do
      expect { perform }.to change { merge_request.running_scan_result_policy_violations.count }.from(3).to(0)

      expect(merge_request.scan_result_policy_violations).to all(be_skipped)
    end

    it 'updates approvals to be required' do
      perform

      expect(merge_request.approval_rules.report_approver).to all(have_attributes(approvals_required: 1))
    end

    it 'logs a message' do
      allow(Gitlab::AppJsonLogger).to receive(:info)
      expect(Gitlab::AppJsonLogger).to receive(:info).with(
        hash_including(
          message: 'Policy evaluation timed out, skipping and requiring approvals',
          Labkit::Fields::GL_PIPELINE_ID => pipeline.id,
          Labkit::Fields::GL_PROJECT_PATH => project.full_path,
          merge_request_id: merge_request.id,
          decision: 'timed_out',
          approval_rule_ids: a_collection_containing_exactly(*merge_request.approval_rules.report_approver.map(&:id)),
          pipeline_scans: [],
          head_pipeline_id: pipeline.id,
          head_pipeline_status: 'success',
          pipeline_creation_wait_exceeded: false))

      perform
    end

    context 'when the merge request has no head pipeline' do
      before do
        merge_request.update!(head_pipeline_id: nil)
      end

      it 'logs the timeout without head pipeline details' do
        allow(Gitlab::AppJsonLogger).to receive(:info)
        expect(Gitlab::AppJsonLogger).to receive(:info).with(
          hash_including(
            message: 'Policy evaluation timed out, skipping and requiring approvals',
            decision: 'timed_out',
            head_pipeline_id: nil,
            head_pipeline_status: nil))

        perform
      end
    end

    describe 're-evaluation after the timeout' do
      let(:sync_worker) { Security::ScanResultPolicies::SyncMergeRequestApprovalsWorker }
      let(:any_merge_request_worker) { Security::ScanResultPolicies::SyncAnyMergeRequestApprovalRulesWorker }
      let(:license_worker) { Ci::SyncReportsToReportApprovalRulesWorker }

      def expect_reevaluation_log(**fields)
        allow(Gitlab::AppJsonLogger).to receive(:info)
        expect(Gitlab::AppJsonLogger).to receive(:info).with(
          hash_including(
            message: 'Re-evaluating merge request after policy evaluation timeout',
            Labkit::Fields::GL_PIPELINE_ID => pipeline.id,
            Labkit::Fields::GL_PROJECT_PATH => project.full_path,
            merge_request_id: merge_request.id,
            decision: 'reevaluated',
            **fields))
      end

      it 're-evaluates the merge request in case the pending evaluation was lost' do
        expect(sync_worker).to receive(:perform_async).with(pipeline.id, merge_request.id)

        perform
      end

      it 'logs the re-evaluation inputs' do
        expect_reevaluation_log(pipeline_complete: true, ingestion_pending: false)

        perform
      end

      it 're-evaluates the skipped any_merge_request and license_scanning rules' do
        expect(any_merge_request_worker).to receive(:perform_async).with(merge_request.id)
        expect(license_worker).to receive(:perform_async).with(pipeline.id)

        perform
      end

      context 'when only scan_finding violations are running' do
        before do
          merge_request.scan_result_policy_violations
            .where.not(approval_policy_rule: approval_policy_rule_scan_finding)
            .update_all(status: :failed)
        end

        it 'does not re-evaluate the other rule types' do
          expect(sync_worker).to receive(:perform_async).with(pipeline.id, merge_request.id)
          expect(any_merge_request_worker).not_to receive(:perform_async)
          expect(license_worker).not_to receive(:perform_async)

          perform
        end

        it 'logs the scan_finding report type' do
          expect_reevaluation_log(report_types: ['scan_finding'])

          perform
        end
      end

      context 'when only license_scanning violations are running' do
        before do
          merge_request.scan_result_policy_violations
            .where.not(approval_policy_rule: approval_policy_rule_license_finding)
            .update_all(status: :failed)
        end

        it 're-evaluates the license_scanning rules but not the any_merge_request rules' do
          expect(license_worker).to receive(:perform_async).with(pipeline.id)
          expect(sync_worker).to receive(:perform_async).with(pipeline.id, merge_request.id)
          expect(any_merge_request_worker).not_to receive(:perform_async)

          perform
        end
      end

      context 'when security reports are not ingested yet' do
        before do
          Ci::Pipeline.id_in(pipeline.id).update_all(finished_at: 11.minutes.ago)
          allow(Security::Scan).to receive(:ingestion_pending?).and_return(true)
        end

        it 'does not re-evaluate the report based rules' do
          expect(sync_worker).not_to receive(:perform_async)
          expect(license_worker).not_to receive(:perform_async)

          perform
        end

        it 're-evaluates the any_merge_request rules' do
          expect(any_merge_request_worker).to receive(:perform_async).with(merge_request.id)

          perform
        end

        it 'logs that ingestion is pending' do
          expect_reevaluation_log(pipeline_complete: true, ingestion_pending: true)

          perform
        end
      end

      context 'when the pipeline is running again and is no longer the head pipeline' do
        before do
          create(:ci_pipeline, :detached_merge_request_pipeline, status: :success, sha: pipeline.sha,
            merge_request: merge_request, head_pipeline_of: merge_request)
          Ci::Pipeline.id_in(pipeline.id).update_all(status: 'running', finished_at: nil)
        end

        it 'does not re-evaluate the merge request' do
          expect(sync_worker).not_to receive(:perform_async)
          expect(any_merge_request_worker).not_to receive(:perform_async)
          expect(license_worker).not_to receive(:perform_async)

          perform
        end

        it 'logs that the pipeline is not complete' do
          expect_reevaluation_log(pipeline_complete: false, ingestion_pending: false)

          perform
        end

        it 'counts the timeout as not ingestion pending without querying the scans', :prometheus do
          expect(Security::Scan).not_to receive(:ingestion_pending?)

          expect { perform }
            .to change { timeout_count(report_type: 'scan_finding', ingestion_pending: 'false') }.by(1)
        end
      end

      context 'when there are no running violations' do
        before do
          merge_request.scan_result_policy_violations.update_all(status: :failed)
        end

        it 'does not re-evaluate the merge request' do
          expect(sync_worker).not_to receive(:perform_async)
          expect(any_merge_request_worker).not_to receive(:perform_async)
          expect(license_worker).not_to receive(:perform_async)

          perform
        end
      end
    end

    context 'when the pipeline finished recently', :freeze_time do
      let(:timeout) { Security::UnenforceablePolicyRulesPipelineNotificationWorker::UNBLOCK_PENDING_VIOLATIONS_TIMEOUT }

      before do
        Ci::Pipeline.id_in(pipeline.id).update_all(finished_at: 3.minutes.ago)
      end

      shared_examples_for 'reschedules itself' do
        it 'does not count a timeout', :prometheus do
          allow(described_class).to receive(:perform_in)
          expect { perform }.not_to change {
            %w[scan_finding license_scanning any_merge_request].product(%w[true false]).sum do |type, pending|
              timeout_count(report_type: type, ingestion_pending: pending)
            end
          }
        end

        it 'reschedules itself instead of unblocking the violations', :aggregate_failures do
          expect(described_class).to receive(:perform_in).with(expected_delay, pipeline.id)

          expect { perform }.not_to change { merge_request.running_scan_result_policy_violations.count }
        end

        it 'logs that the timeout is deferred' do
          allow(described_class).to receive(:perform_in)
          allow(Gitlab::AppJsonLogger).to receive(:info)
          expect(Gitlab::AppJsonLogger).to receive(:info).with(
            hash_including(
              message: 'Policy evaluation timeout deferred until the evaluation window elapses',
              Labkit::Fields::GL_PIPELINE_ID => pipeline.id,
              Labkit::Fields::GL_PROJECT_PATH => project.full_path,
              decision: 'deferred',
              delay_s: expected_delay.to_f,
              ingestion_pending: ingestion_pending))

          perform
        end
      end

      shared_examples_for 'unblocks the violations' do
        it 'unblocks running scan_result_policy_violations by marking them as skipped', :aggregate_failures do
          expect(described_class).not_to receive(:perform_in)

          expect { perform }.to change { merge_request.running_scan_result_policy_violations.count }.from(3).to(0)
        end
      end

      context 'when security reports are not ingested yet' do
        before do
          allow(Security::Scan).to receive(:ingestion_pending?).and_return(true)
        end

        it_behaves_like 'reschedules itself' do
          let(:expected_delay) { timeout }
          let(:ingestion_pending) { true }
        end

        context 'when the pipeline finished longer ago than the maximum ingestion wait' do
          before do
            Ci::Pipeline.id_in(pipeline.id).update_all(finished_at: 11.minutes.ago)
          end

          it_behaves_like 'unblocks the violations'
        end

        context 'when the pipeline is blocked on manual jobs' do
          before do
            Ci::Pipeline.id_in(pipeline.id).update_all(status: 'manual', finished_at: nil, updated_at: 3.minutes.ago)
          end

          it_behaves_like 'reschedules itself' do
            let(:expected_delay) { timeout }
            let(:ingestion_pending) { true }
          end

          context 'when it has been blocked longer than the maximum ingestion wait' do
            before do
              Ci::Pipeline.id_in(pipeline.id).update_all(updated_at: 11.minutes.ago)
            end

            it_behaves_like 'unblocks the violations'
          end
        end
      end

      context 'when security reports were ingested within the timeout' do
        before do
          create(:security_scan, :latest_successful, pipeline: pipeline, project: project, updated_at: 30.seconds.ago)
        end

        it_behaves_like 'reschedules itself' do
          let(:expected_delay) { timeout - 30.seconds }
          let(:ingestion_pending) { false }
        end
      end

      context 'when security reports were ingested longer ago than the timeout' do
        before do
          create(:security_scan, :latest_successful, pipeline: pipeline, project: project,
            updated_at: (timeout + 1.second).ago)
        end

        it_behaves_like 'unblocks the violations'
      end

      context 'when the pipeline has no security reports' do
        it_behaves_like 'unblocks the violations'
      end
    end

    context 'when there are completed violations' do
      let!(:violations) do
        create(:scan_result_policy_violation, :running, project: project, merge_request: merge_request,
          scan_result_policy_read: scan_result_policy_reads.first, approval_policy_rule: approval_policy_rules.first)
        create(:scan_result_policy_violation, :failed, project: project, merge_request: merge_request,
          scan_result_policy_read: scan_result_policy_reads.second, approval_policy_rule: approval_policy_rules.second)
        create(:scan_result_policy_violation, :warn, project: project, merge_request: merge_request,
          scan_result_policy_read: scan_result_policy_reads.third, approval_policy_rule: approval_policy_rules.third)
      end

      it 'only updates the running scan_result_policy_violations and not the completed ones', :aggregate_failures do
        perform

        violations_map = merge_request.scan_result_policy_violations.reload.index_by(&:scan_result_policy_read)
        expect(violations_map[scan_result_policy_reads.first]).to be_skipped
        expect(violations_map[scan_result_policy_reads.second]).to be_failed
        expect(violations_map[scan_result_policy_reads.third]).to be_warn
      end
    end

    context 'when there are other approval rules' do
      let(:other_approval_project_rule) do
        create(:approval_project_rule, name: 'Non-policy rule', project: project, approvals_required: 1)
      end

      let!(:other_approval_rule) do
        create(:approval_merge_request_rule, merge_request: merge_request, name: 'Non-policy-rule',
          approvals_required: 0, approval_project_rule: other_approval_project_rule)
      end

      it 'does not update approvals for the regular rule' do
        expect { perform }.not_to change { other_approval_rule.reload.approvals_required }
      end
    end

    context 'when feature is not licensed' do
      let(:feature_licensed) { false }

      it_behaves_like 'does not update merge request violations'
      it_behaves_like 'does not update merge request report_approver approvals'
      it_behaves_like 'does not count a timeout'
    end

    context 'when there are no opened merge requests for the head pipeline' do
      before do
        merge_request.update!(state: 'closed')
      end

      it_behaves_like 'does not update merge request violations'
      it_behaves_like 'does not update merge request report_approver approvals'
    end

    context 'when the latest merge request diff has no commits' do
      before do
        MergeRequestDiffCommit.where(merge_request_diff_id: merge_request.latest_merge_request_diff_id).delete_all
      end

      it 'unblocks running scan_result_policy_violations by marking them as skipped' do
        expect { perform }.to change { merge_request.running_scan_result_policy_violations.count }.from(3).to(0)
      end
    end

    context 'when there are no running violations' do
      before do
        merge_request.scan_result_policy_violations.update_all(status: :failed)
      end

      it 'does not change scan_result_policy_violations' do
        perform

        expect(merge_request.scan_result_policy_violations.reload).to all(be_failed)
      end

      it_behaves_like 'does not update merge request report_approver approvals'
      it_behaves_like 'does not count a timeout'
    end

    context 'when there are no report_approver approval_rules' do
      let!(:approval_merge_request_scan_finding_rule) { nil }
      let!(:approval_merge_request_license_scanning_rule) { nil }
      let!(:approval_merge_request_any_merge_request_rule) { nil }

      it_behaves_like 'does not update merge request violations'
      it_behaves_like 'does not update merge request report_approver approvals'
    end

    context 'when the merge request head pipeline is a different pipeline' do
      let(:head_pipeline_status) { :running }

      before do
        create(:ci_pipeline, :detached_merge_request_pipeline,
          status: head_pipeline_status,
          sha: pipeline.sha,
          merge_request: merge_request,
          head_pipeline_of: merge_request)
      end

      context 'when it is still running' do
        it_behaves_like 'does not update merge request violations'

        it 'logs that the timeout is skipped' do
          allow(Gitlab::AppJsonLogger).to receive(:info)
          expect(Gitlab::AppJsonLogger).to receive(:info).with(
            hash_including(
              message: 'Policy evaluation timeout skipped while awaiting head pipeline',
              Labkit::Fields::GL_PIPELINE_ID => pipeline.id,
              Labkit::Fields::GL_PROJECT_PATH => project.full_path,
              merge_request_id: merge_request.id,
              decision: 'skipped',
              head_pipeline_id: merge_request.reload.diff_head_pipeline.id,
              head_pipeline_status: 'running',
              waiting_for_pipeline_creation: false))

          perform
        end
      end

      context 'when it has completed' do
        let(:head_pipeline_status) { :success }

        it 'unblocks running scan_result_policy_violations by marking them as skipped' do
          expect { perform }.to change { merge_request.running_scan_result_policy_violations.count }.from(3).to(0)
        end
      end
    end

    context 'when the head pipeline is running again' do
      before do
        Ci::Pipeline.id_in(pipeline.id).update_all(status: 'running', finished_at: 3.minutes.ago)
      end

      it_behaves_like 'does not update merge request violations'
      it_behaves_like 'does not count a timeout'

      it 'logs that the timeout is skipped' do
        allow(Gitlab::AppJsonLogger).to receive(:info)
        expect(Gitlab::AppJsonLogger).to receive(:info).with(
          hash_including(
            message: 'Policy evaluation timeout skipped while awaiting head pipeline',
            Labkit::Fields::GL_PIPELINE_ID => pipeline.id,
            decision: 'skipped',
            head_pipeline_id: pipeline.id,
            head_pipeline_status: 'running',
            waiting_for_pipeline_creation: false))

        perform
      end
    end

    context 'when a pipeline is being created', :clean_gitlab_redis_shared_state do
      let!(:creation_request) { Ci::PipelineCreation::Requests.start_for_merge_request(merge_request) }

      it_behaves_like 'does not update merge request violations'

      it 'logs that the timeout is skipped with waiting_for_pipeline_creation: true' do
        allow(Gitlab::AppJsonLogger).to receive(:info)
        expect(Gitlab::AppJsonLogger).to receive(:info).with(
          hash_including(
            message: 'Policy evaluation timeout skipped while awaiting head pipeline',
            Labkit::Fields::GL_PIPELINE_ID => pipeline.id,
            decision: 'skipped',
            head_pipeline_id: pipeline.id,
            head_pipeline_status: 'success',
            waiting_for_pipeline_creation: true))

        perform
      end

      it 'enqueues the worker again', :freeze_time do
        expect(described_class).to receive(:perform_in).with(
          ::Security::UnenforceablePolicyRulesPipelineNotificationWorker::UNBLOCK_PENDING_VIOLATIONS_TIMEOUT,
          pipeline.id, { 'awaiting_pipeline_creation' => true, 'awaiting_pipeline_creation_since' => Time.current.to_i }
        )

        perform
      end

      context 'when the head pipeline is a different completed pipeline' do
        let!(:head_pipeline) do
          create(:ci_pipeline, :detached_merge_request_pipeline, :success,
            sha: pipeline.sha, merge_request: merge_request, head_pipeline_of: merge_request)
        end

        it_behaves_like 'does not update merge request violations'

        it 'enqueues the worker again on the head pipeline for this merge request', :freeze_time do
          expect(described_class).to receive(:perform_in).with(
            ::Security::UnenforceablePolicyRulesPipelineNotificationWorker::UNBLOCK_PENDING_VIOLATIONS_TIMEOUT,
            head_pipeline.id,
            { 'awaiting_pipeline_creation' => true, 'awaiting_pipeline_creation_since' => Time.current.to_i,
              'merge_request_id' => merge_request.id }
          )

          perform
        end
      end

      context 'when the head pipeline is a different pipeline that has not completed' do
        where(:head_pipeline_status) { %i[running scheduled created canceling] }

        with_them do
          before do
            create(:ci_pipeline, :detached_merge_request_pipeline, status: head_pipeline_status,
              sha: pipeline.sha, merge_request: merge_request, head_pipeline_of: merge_request)
          end

          it_behaves_like 'does not update merge request violations'

          it 'does not enqueue the worker again' do
            expect(described_class).not_to receive(:perform_in)

            perform
          end
        end
      end

      context 'when the merge request has no head pipeline' do
        before do
          merge_request.update!(head_pipeline_id: nil)
        end

        it_behaves_like 'does not update merge request violations'

        it 'logs the timeout with nil head pipeline details' do
          allow(Gitlab::AppJsonLogger).to receive(:info)
          expect(Gitlab::AppJsonLogger).to receive(:info).with(
            hash_including(
              message: 'Policy evaluation timeout skipped while awaiting head pipeline',
              Labkit::Fields::GL_PIPELINE_ID => pipeline.id,
              decision: 'skipped',
              head_pipeline_id: nil,
              head_pipeline_status: nil,
              waiting_for_pipeline_creation: true))

          perform
        end

        it 'enqueues the worker again', :freeze_time do
          expect(described_class).to receive(:perform_in).with(
            ::Security::UnenforceablePolicyRulesPipelineNotificationWorker::UNBLOCK_PENDING_VIOLATIONS_TIMEOUT,
            pipeline.id,
            { 'awaiting_pipeline_creation' => true, 'awaiting_pipeline_creation_since' => Time.current.to_i }
          )

          perform
        end
      end

      context 'when the creation request succeeded' do
        before do
          Ci::PipelineCreation::Requests.succeeded(creation_request, pipeline.id)
        end

        it 'unblocks running scan_result_policy_violations by marking them as skipped' do
          expect { perform }.to change { merge_request.running_scan_result_policy_violations.count }.from(3).to(0)
        end
      end

      context 'when the creation request failed' do
        before do
          Ci::PipelineCreation::Requests.failed(creation_request, 'error')
        end

        it 'unblocks running scan_result_policy_violations by marking them as skipped' do
          expect { perform }.to change { merge_request.running_scan_result_policy_violations.count }.from(3).to(0)
        end
      end

      context 'when policy_timeout_waits_for_pipeline_creation is disabled' do
        before do
          stub_feature_flags(policy_timeout_waits_for_pipeline_creation: false)
        end

        it 'unblocks running scan_result_policy_violations by marking them as skipped' do
          expect { perform }.to change { merge_request.running_scan_result_policy_violations.count }.from(3).to(0)
        end
      end
    end

    context 'when rescheduled while awaiting pipeline creation', :clean_gitlab_redis_shared_state, :freeze_time do
      let(:waiting_since) { 5.minutes.ago.to_i }
      let(:params) { { 'awaiting_pipeline_creation' => true, 'awaiting_pipeline_creation_since' => waiting_since } }

      subject(:perform) { described_class.new.perform(pipeline.id, params) }

      it 'unblocks running scan_result_policy_violations by marking them as skipped' do
        expect { perform }.to change { merge_request.running_scan_result_policy_violations.count }.from(3).to(0)
      end

      context 'when a pipeline is still being created' do
        before do
          Ci::PipelineCreation::Requests.start_for_merge_request(merge_request)
        end

        it_behaves_like 'does not update merge request violations'

        it 'keeps the original wait start when enqueuing the worker again' do
          expect(described_class).to receive(:perform_in).with(
            ::Security::UnenforceablePolicyRulesPipelineNotificationWorker::UNBLOCK_PENDING_VIOLATIONS_TIMEOUT,
            pipeline.id, params)

          perform
        end

        context 'when it has waited longer than MAX_PIPELINE_CREATION_WAIT' do
          let(:waiting_since) { (described_class::MAX_PIPELINE_CREATION_WAIT + 1.minute).ago.to_i }

          it 'unblocks running scan_result_policy_violations by marking them as skipped' do
            expect { perform }.to change { merge_request.running_scan_result_policy_violations.count }.from(3).to(0)
          end

          it 'does not enqueue the worker again' do
            expect(described_class).not_to receive(:perform_in)

            perform
          end

          it 'logs the timeout with pipeline_creation_wait_exceeded: true' do
            allow(Gitlab::AppJsonLogger).to receive(:info)
            expect(Gitlab::AppJsonLogger).to receive(:info).with(
              hash_including(
                message: 'Policy evaluation timed out, skipping and requiring approvals',
                decision: 'timed_out',
                pipeline_creation_wait_exceeded: true))

            perform
          end
        end
      end

      context 'when the job was enqueued without a wait start' do
        let(:params) { { 'awaiting_pipeline_creation' => true } }

        before do
          Ci::PipelineCreation::Requests.start_for_merge_request(merge_request)
        end

        it 'starts the wait when enqueuing the worker again' do
          expect(described_class).to receive(:perform_in).with(
            ::Security::UnenforceablePolicyRulesPipelineNotificationWorker::UNBLOCK_PENDING_VIOLATIONS_TIMEOUT,
            pipeline.id, params.merge('awaiting_pipeline_creation_since' => Time.current.to_i))

          perform
        end
      end

      context 'when a newer head pipeline was saved' do
        before do
          newer_pipeline = create(:ci_pipeline, :success, project: project, ref: merge_request.source_branch,
            sha: merge_request.diff_head_sha)
          merge_request.update!(head_pipeline: newer_pipeline)
        end

        it_behaves_like 'does not update merge request violations'
      end

      context 'when the merge request has no head pipeline' do
        before do
          merge_request.update!(head_pipeline: nil)
        end

        it 'unblocks running scan_result_policy_violations by marking them as skipped' do
          expect { perform }.to change { merge_request.running_scan_result_policy_violations.count }.from(3).to(0)
        end
      end
    end

    context 'when the merge request comes from a fork' do
      let_it_be(:forked_project) { fork_project(project, nil, repository: true) }
      let_it_be_with_reload(:merge_request) do
        create(:ee_merge_request, source_project: forked_project, target_project: project)
      end

      let_it_be_with_reload(:pipeline) do
        create(:ci_pipeline,
          status: :success,
          ref: merge_request.source_branch,
          head_pipeline_of: merge_request,
          project: forked_project)
      end

      it 'unblocks running scan_result_policy_violations by marking them as skipped', :aggregate_failures do
        expect { perform }.to change { merge_request.running_scan_result_policy_violations.count }.from(3).to(0)

        expect(merge_request.scan_result_policy_violations).to all(be_skipped)
      end

      it 'updates approvals to be required' do
        perform

        expect(merge_request.approval_rules.report_approver).to all(have_attributes(approvals_required: 1))
      end

      # stub_licensed_features is global, so the fork is licensed here too and the
      # examples above would pass even when gating on the pipeline's project. This
      # pins the subject of the check instead.
      it 'evaluates policy availability against the target project, not the fork' do
        expect(::Security::PolicyAvailability).to receive(:any_available?).with(project).and_call_original
        expect(::Security::PolicyAvailability).not_to receive(:any_available?).with(forked_project)

        perform
      end

      context 'when policies are not available for the target project' do
        before do
          allow(::Security::PolicyAvailability).to receive(:any_available?).and_call_original
          allow(::Security::PolicyAvailability).to receive(:any_available?).with(project).and_return(false)
        end

        it_behaves_like 'does not update merge request violations'
        it_behaves_like 'does not update merge request report_approver approvals'
      end
    end
  end

  context 'with a merge_request_id param' do
    let(:params) { { 'merge_request_id' => merge_request.id } }

    subject(:perform) { described_class.new.perform(pipeline.id, params) }

    context 'when the head SHA lookup misses the merge request' do
      before do
        # A latest diff without commits, as for a source branch with no changes.
        MergeRequestDiffCommit.where(merge_request_diff_id: merge_request.latest_merge_request_diff_id).delete_all
      end

      it 'unblocks running scan_result_policy_violations by marking them as skipped', :aggregate_failures do
        expect { perform }.to change { merge_request.running_scan_result_policy_violations.count }.from(3).to(0)

        expect(merge_request.scan_result_policy_violations).to all(be_skipped)
      end
    end

    context 'when the head pipeline changed after the job was enqueued' do
      before do
        newer_pipeline = create(:ci_pipeline, :success, project: project, ref: merge_request.source_branch,
          sha: merge_request.diff_head_sha)
        merge_request.update!(head_pipeline: newer_pipeline)
      end

      it_behaves_like 'does not update merge request violations'
    end

    context 'when the merge request has no head pipeline' do
      before do
        merge_request.update!(head_pipeline: nil)
      end

      it_behaves_like 'does not update merge request violations'
    end

    context 'when the merge request is not open' do
      before do
        merge_request.update!(state: 'merged')
      end

      it_behaves_like 'does not update merge request violations'
    end

    context 'when a pipeline is being created', :clean_gitlab_redis_shared_state do
      before do
        Ci::PipelineCreation::Requests.start_for_merge_request(merge_request)
      end

      it 'keeps the params when enqueuing the worker again', :freeze_time do
        expect(described_class).to receive(:perform_in).with(
          Security::UnenforceablePolicyRulesPipelineNotificationWorker::UNBLOCK_PENDING_VIOLATIONS_TIMEOUT,
          pipeline.id, params.merge('awaiting_pipeline_creation' => true,
            'awaiting_pipeline_creation_since' => Time.current.to_i))

        perform
      end
    end

    context 'when the pipeline finished recently', :freeze_time do
      before do
        Ci::Pipeline.id_in(pipeline.id).update_all(finished_at: 3.minutes.ago)
        allow(Security::Scan).to receive(:ingestion_pending?).and_return(true)
      end

      it 'keeps the params when rescheduling itself' do
        expect(described_class).to receive(:perform_in).with(
          Security::UnenforceablePolicyRulesPipelineNotificationWorker::UNBLOCK_PENDING_VIOLATIONS_TIMEOUT,
          pipeline.id, params)

        perform
      end
    end
  end

  context 'without pipeline found' do
    let(:pipeline_id) { non_existing_record_id }

    it_behaves_like 'does not update merge request violations'
    it_behaves_like 'does not update merge request report_approver approvals'
    it_behaves_like 'does not count a timeout'
  end

  describe '.idempotency_arguments' do
    it 'drops the wait start so chains on the same pipeline share a key' do
      params = { 'awaiting_pipeline_creation' => true, 'merge_request_id' => 1 }

      expect(described_class.idempotency_arguments([1, params.merge('awaiting_pipeline_creation_since' => 123)]))
        .to eq([1, params])
    end

    it 'keeps arguments without a wait start unchanged' do
      expect(described_class.idempotency_arguments([1])).to eq([1])
      expect(described_class.idempotency_arguments([1, { 'merge_request_id' => 1 }]))
        .to eq([1, { 'merge_request_id' => 1 }])
    end
  end

  private

  def create_project_rule(type, policy)
    create(:approval_project_rule, type, name: "#{type} policy rule", project: project,
      approvals_required: 1,
      scan_result_policy_read: policy)
  end

  def create_mr_rule(project_rule, policy_rule)
    create(:report_approver_rule, project_rule.report_type.to_sym, merge_request: merge_request,
      approval_project_rule: project_rule,
      approvals_required: 0,
      scan_result_policy_read: project_rule.scan_result_policy_read,
      approval_policy_rule: policy_rule)
  end
end
