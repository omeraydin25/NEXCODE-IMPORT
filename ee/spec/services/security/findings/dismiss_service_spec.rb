# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::Findings::DismissService, feature_category: :vulnerability_management do
  before do
    stub_licensed_features(security_dashboard: true)
  end

  let_it_be(:user) { create(:user) }

  let!(:finding) { create(:security_finding) }
  let!(:dismissal_reason) { nil }
  let!(:comment) { nil }
  let(:service) do
    described_class.new(user: user, security_finding: finding, comment: comment, dismissal_reason: dismissal_reason)
  end

  subject(:dismiss_finding) { service.execute }

  describe 'pre-existing state policy re-evaluation' do
    before do
      finding.project.add_maintainer(user)
    end

    it_behaves_like 'syncs pre-existing state approval policy rules on triage' do
      let(:triaged_project) { finding.project }
      let(:perform_triage) { dismiss_finding }
    end
  end

  describe '#execute' do
    context 'when the user is authorized' do
      before do
        finding.project.add_maintainer(user)
      end

      context 'when comment is added' do
        let(:comment) { 'Dismissal Comment' }

        it 'dismisses a finding with comment', :aggregate_failures do
          freeze_time do
            dismiss_finding

            aggregate_failures do
              expect(finding.feedbacks.where(feedback_type: "dismissal").last)
                .to have_attributes(
                  comment: comment,
                  pipeline_id: finding.pipeline.id,
                  feedback_type: 'dismissal',
                  migrated_to_state_transition: true
                )
            end
          end
        end

        context 'when dismissal feedback already exists for finding' do
          let!(:feedback) do
            create(:vulnerability_feedback, project: finding.project, finding_uuid: finding.uuid, comment: nil)
          end

          it 'updates comment for dismissed finding feedback' do
            expect { dismiss_finding }.to change { feedback.reload.comment }.from(nil).to(comment)
          end

          context 'when deleting a comment' do
            let(:comment) { '' }

            it 'removes the comment' do
              dismiss_finding

              expect(feedback.reload.comment).to be_nil
              expect(feedback.reload.comment_author).to be_nil
              expect(feedback.reload.comment_timestamp).to be_nil
            end
          end
        end
      end

      context 'when the tracked context is busy' do
        let(:comment) { 'New dismissal comment' }
        let!(:feedback) do
          create(:vulnerability_feedback, project: finding.project, finding_uuid: finding.uuid,
            comment: 'Original', comment_author: user, comment_timestamp: Time.current)
        end

        before do
          allow_next_instance_of(Vulnerabilities::FindOrCreateFromSecurityFindingService) do |service|
            allow(service).to receive(:execute).and_return(
              ServiceResponse.error(message: 'Please retry', reason: :tracked_context_busy)
            )
          end
        end

        it 'rolls back the feedback update and returns an error', :aggregate_failures do
          expect(service).not_to receive(:trigger_webhook_event)
          expect(service).not_to receive(:schedule_sync_merge_request_approvals_worker)

          expect { dismiss_finding }.not_to change { feedback.reload.comment }
          expect(dismiss_finding).to be_error
          expect(dismiss_finding.message).to include('Please retry')
        end

        context 'when feedback has not been created yet' do
          let!(:feedback) { nil }

          it 'rolls back newly created feedback and returns an error', :aggregate_failures do
            expect(service).not_to receive(:trigger_webhook_event)

            expect { dismiss_finding }.not_to change { Vulnerabilities::Feedback.count }
            expect(dismiss_finding).to be_error
            expect(dismiss_finding.message).to include('Please retry')
          end
        end
      end

      context 'when the dismissal_reason is added' do
        let(:dismissal_reason) { 'used_in_tests' }

        it 'dismisses a finding', :aggregate_failures do
          dismiss_finding

          expect(finding.feedbacks.where(feedback_type: "dismissal").last)
            .to have_attributes(
              dismissal_reason: dismissal_reason,
              feedback_type: 'dismissal',
              migrated_to_state_transition: true
            )
        end
      end

      context 'when Vulnerabilities::Feedback creation fails' do
        let(:create_service_double) do
          instance_double(VulnerabilityFeedback::CreateService, execute: service_failure_payload)
        end

        let(:service_failure_payload) do
          {
            status: :error,
            message: errors_double
          }
        end

        let(:errors_double) { instance_double(ActiveModel::Errors, full_messages: error_messages_array) }
        let(:error_messages_array) { instance_double(Array, join: "something went wrong") }

        before do
          allow(VulnerabilityFeedback::CreateService).to receive(:new).and_return(create_service_double)
        end

        it 'returns the error' do
          expect(create_service_double).to receive(:execute).once

          result = dismiss_finding

          expect(result).not_to be_success
          expect(result.http_status).to be(:unprocessable_entity)
          expect(result.message).to eq("failed to dismiss security finding: something went wrong")
        end
      end

      context 'when security dashboard feature is disabled' do
        before do
          stub_licensed_features(security_dashboard: false)
        end

        it 'raises an "access denied" error' do
          result = dismiss_finding

          expect(result).not_to be_success
          expect(result.http_status).to be(:forbidden)
          expect(result.message).to eq("Access denied")
        end
      end

      context 'when Vulnerabilities::FindOrCreateFromSecurityFindingService returns vulnerability successfully' do
        let(:vulnerability) do
          create(:vulnerability,
            project: finding.project, findings: [create(:vulnerabilities_finding, uuid: finding.uuid)])
        end

        let(:comment) { "Dismissal comment" }
        let(:dismissal_reason) { Vulnerabilities::DismissalReasonEnum.values[:false_positive] }
        let(:security_finding_params) do
          { security_finding_uuid: finding.uuid,
            comment: comment,
            dismissal_reason: dismissal_reason }
        end

        let(:service_double) do
          instance_double(::Vulnerabilities::FindOrCreateFromSecurityFindingService,
            execute: ServiceResponse.success(payload: { vulnerability: vulnerability }))
        end

        before do
          allow(::Vulnerabilities::FindOrCreateFromSecurityFindingService)
            .to receive(:new).with(
              project: finding.project,
              current_user: user,
              params: security_finding_params,
              state: :dismissed,
              present_on_default_branch: false
            ).and_return(service_double)
        end

        it 'returns security finding with success response' do
          response = dismiss_finding

          expect(response).to be_success
          expect(response.payload[:security_finding]).to eq(finding)
        end

        it 'triggers webhook event when vulnerability state is changed' do
          expect(vulnerability).to receive(:trigger_webhook_event)

          dismiss_finding
        end

        describe 'scheduling sync merge request approvals worker' do
          let(:project) { create(:project) }
          let(:merge_request) { create(:merge_request, source_project: project) }
          let(:pipeline) { create(:ci_pipeline, project: project, merge_request: merge_request) }
          let(:scan) { create(:security_scan, pipeline: pipeline, project: project) }
          let(:finding) { create(:security_finding, scan: scan) }

          let(:security_finding_params) do
            { security_finding_uuid: finding.uuid,
              comment: comment,
              dismissal_reason: dismissal_reason }
          end

          let(:service_double) do
            instance_double(::Vulnerabilities::FindOrCreateFromSecurityFindingService,
              execute: ServiceResponse.success(payload: { vulnerability: vulnerability }))
          end

          before do
            project.add_maintainer(user)
            allow(::Vulnerabilities::FindOrCreateFromSecurityFindingService)
              .to receive(:new).with(
                project: finding.project,
                current_user: user,
                params: security_finding_params,
                state: :dismissed,
                present_on_default_branch: false
              ).and_return(service_double)
          end

          context 'when pipeline has a merge request' do
            it 'schedules the sync worker with 1 minute delay' do
              expect(Security::ScanResultPolicies::SyncFindingsToApprovalRulesWorker)
                .to receive(:perform_in).with(1.minute, pipeline.id)

              dismiss_finding
            end
          end

          context 'when pipeline does not have a merge request' do
            let(:pipeline) { create(:ci_pipeline, project: project, merge_request: nil) }

            it 'schedules the sync worker with 1 minute delay' do
              expect(Security::ScanResultPolicies::SyncFindingsToApprovalRulesWorker)
                .to receive(:perform_in).with(1.minute, pipeline.id)

              dismiss_finding
            end
          end

          context 'when dismissal fails' do
            let(:create_service_double) do
              instance_double(VulnerabilityFeedback::CreateService, execute: service_failure_payload)
            end

            let(:service_failure_payload) do
              {
                status: :error,
                message: errors_double
              }
            end

            let(:errors_double) { instance_double(ActiveModel::Errors, full_messages: error_messages_array) }
            let(:error_messages_array) { instance_double(Array, join: "something went wrong") }

            before do
              allow(VulnerabilityFeedback::CreateService).to receive(:new).and_return(create_service_double)
            end

            it 'does not schedule the sync worker when dismissal fails' do
              expect(Security::ScanResultPolicies::SyncFindingsToApprovalRulesWorker)
                .not_to receive(:perform_in)

              dismiss_finding
            end
          end
        end
      end

      describe 'vulnerability webhooks' do
        let_it_be(:project) { create(:project) }
        let_it_be(:pipeline) { create(:ci_pipeline, :success, project: project) }
        let_it_be(:build) { create(:ci_build, :success, name: 'dast', pipeline: pipeline) }
        let_it_be(:artifact) { create(:ee_ci_job_artifact, :dast, job: build) }
        let_it_be(:scan) { create(:security_scan, :latest_successful, scan_type: :dast, build: artifact.job) }
        let_it_be_with_reload(:report) { create(:ci_reports_security_report, pipeline: pipeline, type: :dast) }
        let_it_be(:default_context) { create(:security_project_tracked_context, :default, project: project) }

        let(:report_finding) do
          Gitlab::Ci::Parsers::Security::Dast.parse!(File.read(artifact.file.path), report)
          report.findings.first
        end

        let!(:finding) do
          create(:security_finding, :with_finding_data, severity: report_finding.severity,
            uuid: report_finding.uuid, scan: scan)
        end

        let_it_be(:hook) { create(:project_hook, project: project, vulnerability_events: true) }

        def expect_vulnerability_webhooks(count)
          expect(WebHookWorker).to receive(:perform_async)
            .with(hook.id, anything, 'vulnerability_hooks', anything)
            .exactly(count).times
        end

        context 'when the finding has no vulnerability' do
          it 'creates a dismissed vulnerability and sends one webhook', :aggregate_failures do
            expect_vulnerability_webhooks(1)

            expect { dismiss_finding }.to change { project.vulnerabilities.count }.by(1)
            expect(project.vulnerabilities.sole).to be_dismissed
          end
        end

        context 'when the finding already has a vulnerability' do
          let!(:vulnerability) do
            create(:vulnerability, :detected, project: project,
              findings: [create(:vulnerabilities_finding, project: project, uuid: finding.uuid)])
          end

          it 'dismisses the vulnerability and sends one webhook', :aggregate_failures do
            expect_vulnerability_webhooks(1)

            dismiss_finding

            expect(vulnerability.reload).to be_dismissed
          end
        end
      end
    end

    context 'when the user cannot dismiss_vulnerability' do
      before do
        finding.project.add_maintainer(user)

        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :dismiss_vulnerability, finding.project).and_return(false)
      end

      it 'returns an access denied error' do
        result = dismiss_finding

        expect(result).not_to be_success
        expect(result.http_status).to be(:forbidden)
      end
    end

    context 'when the user is not authorized' do
      it 'raises an "access denied" error' do
        result = dismiss_finding

        expect(result).not_to be_success
        expect(result.http_status).to be(:forbidden)
        expect(result.message).to eq("Access denied")
      end
    end

    context 'when the finding is dismissed from a merge request' do
      let_it_be(:project) { create(:project, :repository) }
      let_it_be(:merge_request) do
        create(:merge_request, source_project: project, target_project: project,
          source_branch: 'feature-branch', target_branch: 'release-19-4')
      end

      let_it_be(:pipeline) do
        create(:ci_pipeline, :success, project: project, ref: 'feature-branch', merge_request: merge_request)
      end

      let_it_be(:build) { create(:ci_build, :success, name: 'dast', pipeline: pipeline) }
      let_it_be(:artifact) { create(:ee_ci_job_artifact, :dast, job: build) }
      let_it_be_with_reload(:report) { create(:ci_reports_security_report, pipeline: pipeline, type: :dast) }
      let_it_be(:scan) { create(:security_scan, :latest_successful, scan_type: :dast, build: artifact.job) }

      let!(:target_context) do
        create(:security_project_tracked_context, :tracked, project: project, context_name: 'release-19-4')
      end

      let(:report_finding) do
        Gitlab::Ci::Parsers::Security::Dast.parse!(File.read(artifact.file.path), report)
        report.merge!(report)
        report.findings.first
      end

      let!(:finding) do
        create(:security_finding, :with_finding_data, severity: report_finding.severity,
          uuid: report_finding.uuid, context_unaware_uuid: report_finding.context_unaware_uuid, scan: scan)
      end

      let(:target_context_uuid) do
        Security::VulnerabilityUUID.generate(
          report_type: report_finding.report_type,
          primary_identifier_fingerprint: report_finding.primary_identifier_fingerprint,
          location_fingerprint: report_finding.location_fingerprint,
          project_id: project.id,
          tracked_context: target_context
        )
      end

      before_all do
        project.add_maintainer(user)
      end

      it 'mirrors the dismissal into the target branch context' do
        expect(dismiss_finding).to be_success

        vulnerability = project.vulnerabilities.last

        expect(vulnerability).to be_dismissed
        expect(Vulnerabilities::Finding.by_uuid(target_context_uuid).pick(:vulnerability_id))
          .to eq(vulnerability.id)
      end

      it 'records the context-unaware UUID on both findings' do
        dismiss_finding

        findings = Vulnerabilities::Finding.by_uuid([finding.uuid, target_context_uuid])

        expect(finding.context_unaware_uuid).to be_present
        expect(findings.count).to eq(2)
        expect(findings.map(&:context_unaware_uuid).uniq).to eq([finding.context_unaware_uuid])
      end
    end
  end
end
