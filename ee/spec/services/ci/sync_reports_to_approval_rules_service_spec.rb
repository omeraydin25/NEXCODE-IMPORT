# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::SyncReportsToApprovalRulesService, '#execute', feature_category: :security_policy_management do
  let_it_be(:project) { create(:project, :public, :repository) }

  let(:merge_request) { create(:merge_request, source_project: project) }
  let(:pipeline) { create(:ee_ci_pipeline, :success, project: project, merge_requests_as_head_pipeline: [merge_request]) }
  let(:base_pipeline) { create(:ee_ci_pipeline, :success, project: project, ref: merge_request.target_branch, sha: merge_request.diff_base_sha) }
  let(:scanners) { %w[dependency_scanning] }
  let(:vulnerabilities_allowed) { 0 }
  let(:severity_levels) { %w[high unknown] }
  let(:vulnerability_states) { %w[newly_detected] }

  subject(:sync_rules) { described_class.new(pipeline).execute }

  before do
    allow(::Vulnerabilities::TriggerFalsePositiveDetectionWorkflowWorker).to receive(:perform_async)
    allow(Ci::Pipeline).to receive(:find).with(pipeline.id) { pipeline }

    stub_licensed_features(dependency_scanning: true, dast: true, license_scanning: true)
  end

  shared_examples 'a successful execution' do
    it "is successful" do
      expect(sync_rules[:status]).to eq(:success)
    end
  end

  context 'with code coverage rules' do
    let!(:head_pipeline_builds) do
      [
        create(:ci_build, :success, :trace_with_coverage, trace_coverage: 60.0, pipeline: pipeline),
        create(:ci_build, :success, :trace_with_coverage, trace_coverage: 80.0, pipeline: pipeline),
        create(:ci_build, :success, coverage: nil, pipeline: pipeline),
        create(:ci_build, :success, coverage: 40.0, pipeline: pipeline)
      ]
    end

    let!(:report_approver_rule) { create(:report_approver_rule, :code_coverage, merge_request: merge_request, approvals_required: 2) }

    context 'when pipeline is complete' do
      before do
        allow(pipeline).to receive(:complete?).and_return(true)
      end

      context 'and head pipeline coverage is lower than base pipeline coverage' do
        let!(:base_pipeline_builds) do
          [
            create(:ci_build, :success, coverage: 90.0, pipeline: base_pipeline),
            create(:ci_build, :success, coverage: 100.0, pipeline: base_pipeline)
          ]
        end

        it_behaves_like 'a successful execution'

        it "does not lower approvals_required count" do
          expect { sync_rules }
            .not_to change { report_approver_rule.reload.approvals_required }
        end

        it 'does not publish a coverage check passed event' do
          expect { sync_rules }.not_to publish_event(MergeRequests::CoverageCheckPassedCloudEvent)
        end
      end

      context 'and head pipeline coverage is higher than base pipeline coverage' do
        let!(:base_pipeline_builds) do
          [
            create(:ci_build, :success, coverage: 60.0, pipeline: base_pipeline),
            create(:ci_build, :success, coverage: 80.0, pipeline: base_pipeline),
            create(:ci_build, :success, coverage: 30.0, pipeline: base_pipeline)
          ]
        end

        it_behaves_like 'a successful execution'

        it "lowers approvals_required count" do
          expect { sync_rules }
            .to change { report_approver_rule.reload.approvals_required }.from(2).to(0)
        end

        it 'publishes a coverage check passed event' do
          expect { sync_rules }
            .to publish_event(MergeRequests::CoverageCheckPassedCloudEvent)
            .with(merge_request_id: merge_request.id, merge_request_iid: merge_request.iid, project_id: project.id)
        end

        context 'when a failed approval check is cached', :clean_gitlab_redis_cache do
          let(:approval_check) do
            MergeRequests::Mergeability::CheckApprovedService.new(merge_request: merge_request, params: {})
          end

          let(:results_store) { Gitlab::MergeRequests::Mergeability::ResultsStore.new(merge_request: merge_request) }

          before do
            failed = Gitlab::MergeRequests::Mergeability::CheckResult.failed(payload: { identifier: :not_approved })

            results_store.write(merge_check: approval_check, result_hash: failed.to_hash, ttl: approval_check.cache_ttl)
          end

          it 'keeps it' do
            expect { sync_rules }.not_to change { results_store.read(merge_check: approval_check)&.status }
          end

          context 'when add_to_merge_train_skip_availability_check is disabled' do
            before do
              stub_feature_flags(add_to_merge_train_skip_availability_check: false)
            end

            it 'deletes it so auto-merge reads the cleared rule' do
              expect { sync_rules }.to change { results_store.read(merge_check: approval_check) }.to(nil)
            end

            context 'when deleting it fails' do
              before do
                allow_next_instance_of(MergeRequests::Mergeability::CheckApprovedService) do |check|
                  allow(check).to receive(:invalidate).and_raise(Redis::CannotConnectError)
                end
              end

              it 'tracks the error and still publishes the event' do
                expect(Gitlab::ErrorTracking).to receive(:track_exception)
                  .with(an_instance_of(Redis::CannotConnectError), pipeline_id: pipeline.id)

                expect { sync_rules }
                  .to publish_event(MergeRequests::CoverageCheckPassedCloudEvent)
                  .with(merge_request_id: merge_request.id, merge_request_iid: merge_request.iid, project_id: project.id)
              end
            end
          end
        end

        context 'when the rule no longer requires approvals' do
          before do
            report_approver_rule.update!(approvals_required: 0)
          end

          it 'does not publish a coverage check passed event' do
            expect { sync_rules }.not_to publish_event(MergeRequests::CoverageCheckPassedCloudEvent)
          end
        end

        context 'when another merge request shares the head pipeline' do
          let(:other_merge_request) do
            create(:merge_request, source_project: project, target_branch: 'feature_conflict')
          end

          let(:pipeline) do
            create(:ee_ci_pipeline, :success, project: project,
              merge_requests_as_head_pipeline: [merge_request, other_merge_request])
          end

          let(:published_merge_request_ids) { [] }

          before do
            allow(Gitlab::EventStore).to receive(:publish_group) do |events|
              published_merge_request_ids.concat(events.map { |event| event.event_data[:merge_request_id] })
            end
          end

          it 'publishes only for the merge request whose rule was cleared' do
            sync_rules

            expect(published_merge_request_ids).to contain_exactly(merge_request.id)
          end

          context 'when its rule also requires approval' do
            let!(:other_rule) do
              create(:report_approver_rule, :code_coverage, merge_request: other_merge_request, approvals_required: 1)
            end

            it 'publishes for both merge requests and loads their organizations in one query' do
              recorder = ActiveRecord::QueryRecorder.new { sync_rules }

              expect(published_merge_request_ids).to contain_exactly(merge_request.id, other_merge_request.id)
              expect(recorder.log.grep(/FROM "organizations"/).size).to eq(1)
            end
          end
        end

        context 'when MR is merged' do
          let!(:merge_request) { create(:merge_request, source_project: project) }

          before do
            merge_request.mark_as_merged!
          end

          it_behaves_like 'a successful execution'

          it "does not change approvals_required count" do
            expect { subject }
              .not_to change { report_approver_rule.reload.approvals_required }
          end

          it 'does not publish a coverage check passed event' do
            expect { sync_rules }.not_to publish_event(MergeRequests::CoverageCheckPassedCloudEvent)
          end
        end

        context 'when MR is closed' do
          before do
            merge_request.close!
          end

          it "lowers approvals_required count" do
            expect { sync_rules }
              .to change { report_approver_rule.reload.approvals_required }.from(2).to(0)
          end

          it 'does not publish a coverage check passed event' do
            expect { sync_rules }.not_to publish_event(MergeRequests::CoverageCheckPassedCloudEvent)
          end
        end
      end

      context 'and head pipeline coverage is the same as base pipeline coverage' do
        let!(:base_pipeline_builds) do
          [
            create(:ci_build, :success, coverage: 60.0, pipeline: base_pipeline),
            create(:ci_build, :success, coverage: 80.0, pipeline: base_pipeline),
            create(:ci_build, :success, coverage: 40.0, pipeline: base_pipeline)
          ]
        end

        it_behaves_like 'a successful execution'

        it "lowers approvals_required count" do
          expect { sync_rules }
            .to change { report_approver_rule.reload.approvals_required }.from(2).to(0)
        end
      end

      context 'and head pipeline does not have coverage' do
        let!(:head_pipeline_builds) do
          [
            create(:ci_build, :success, coverage: nil, pipeline: pipeline)
          ]
        end

        let!(:base_pipeline_builds) do
          [
            create(:ci_build, :success, coverage: 60.0, pipeline: base_pipeline)
          ]
        end

        it_behaves_like 'a successful execution'

        it "does not lower approvals_required count" do
          expect { sync_rules }
            .not_to change { report_approver_rule.reload.approvals_required }
        end
      end
    end

    context 'when pipeline is incomplete' do
      let!(:base_pipeline_builds) do
        [
          create(:ci_build, :success, coverage: 40.0, pipeline: base_pipeline),
          create(:ci_build, :success, coverage: 30.0, pipeline: base_pipeline)
        ]
      end

      before do
        allow(pipeline).to receive(:complete?).and_return(false)
      end

      it_behaves_like 'a successful execution'

      it "does not lower approvals_required count" do
        expect { sync_rules }
          .not_to change { report_approver_rule.reload.approvals_required }
      end
    end

    context 'when base pipeline is missing' do
      before do
        allow(pipeline).to receive(:complete?).and_return(true)
      end

      it_behaves_like 'a successful execution'

      it "lowers approvals_required count" do
        expect { sync_rules }
          .to change { report_approver_rule.reload.approvals_required }.from(2).to(0)
      end
    end

    context 'when base pipeline does not have coverage' do
      before do
        allow(pipeline).to receive(:complete?).and_return(true)
      end

      let!(:base_pipeline_builds) do
        [
          create(:ci_build, :success, coverage: nil, pipeline: base_pipeline)
        ]
      end

      it_behaves_like 'a successful execution'

      it "does not lower approvals_required count" do
        expect { sync_rules }
          .not_to change { report_approver_rule.reload.approvals_required }
      end
    end

    context 'when coverage_minimum_threshold is set' do
      before do
        stub_feature_flags(coverage_minimum_threshold: true)
        allow(pipeline).to receive(:complete?).and_return(true)
        report_approver_rule.update!(coverage_minimum_threshold: 75.0)
      end

      context 'and coverage is below threshold' do
        let!(:head_pipeline_builds) do
          [create(:ci_build, :success, coverage: 50.0, pipeline: pipeline)]
        end

        let!(:base_pipeline_builds) do
          [create(:ci_build, :success, coverage: 40.0, pipeline: base_pipeline)]
        end

        it_behaves_like 'a successful execution'

        it 'does not lower approvals_required count' do
          expect { sync_rules }
            .not_to change { report_approver_rule.reload.approvals_required }
        end
      end

      context 'and coverage is above threshold and higher than base' do
        let!(:head_pipeline_builds) do
          [create(:ci_build, :success, coverage: 80.0, pipeline: pipeline)]
        end

        let!(:base_pipeline_builds) do
          [create(:ci_build, :success, coverage: 70.0, pipeline: base_pipeline)]
        end

        it_behaves_like 'a successful execution'

        it 'lowers approvals_required count' do
          expect { sync_rules }
            .to change { report_approver_rule.reload.approvals_required }.from(2).to(0)
        end
      end

      context 'and coverage is above threshold but lower than base' do
        let!(:head_pipeline_builds) do
          [create(:ci_build, :success, coverage: 76.0, pipeline: pipeline)]
        end

        let!(:base_pipeline_builds) do
          [create(:ci_build, :success, coverage: 90.0, pipeline: base_pipeline)]
        end

        it_behaves_like 'a successful execution'

        it 'does not lower approvals_required count because coverage decreased' do
          expect { sync_rules }
            .not_to change { report_approver_rule.reload.approvals_required }
        end
      end

      context 'and base pipeline is missing with coverage below threshold' do
        let!(:head_pipeline_builds) do
          [create(:ci_build, :success, coverage: 50.0, pipeline: pipeline)]
        end

        it_behaves_like 'a successful execution'

        it 'does not lower approvals_required count' do
          expect { sync_rules }
            .not_to change { report_approver_rule.reload.approvals_required }
        end
      end

      context 'and base pipeline is missing with coverage above threshold' do
        let!(:head_pipeline_builds) do
          [create(:ci_build, :success, coverage: 80.0, pipeline: pipeline)]
        end

        it_behaves_like 'a successful execution'

        it 'lowers approvals_required count' do
          expect { sync_rules }
            .to change { report_approver_rule.reload.approvals_required }.from(2).to(0)
        end
      end
    end

    context 'when coverage_minimum_threshold feature flag is disabled' do
      before do
        stub_feature_flags(coverage_minimum_threshold: false)
        allow(pipeline).to receive(:complete?).and_return(true)
        report_approver_rule.update!(coverage_minimum_threshold: 75.0)
      end

      let!(:head_pipeline_builds) do
        [create(:ci_build, :success, coverage: 50.0, pipeline: pipeline)]
      end

      let!(:base_pipeline_builds) do
        [create(:ci_build, :success, coverage: 40.0, pipeline: base_pipeline)]
      end

      it 'ignores the threshold and lowers approvals_required because coverage is higher than base' do
        expect { sync_rules }
          .to change { report_approver_rule.reload.approvals_required }.from(2).to(0)
      end
    end
  end

  context "license compliance policy" do
    let(:pipeline) { create(:ci_pipeline, :running, project: project, merge_requests_as_head_pipeline: [merge_request]) }
    let!(:software_license_policy) { create(:software_license_policy, :denied, project: project) }
    let!(:license_compliance_rule) { create(:report_approver_rule, :license_scanning, merge_request: merge_request, approvals_required: 1) }

    specify { expect { subject }.not_to change { license_compliance_rule.reload.approvals_required } }
    specify { expect(subject[:status]).to be(:success) }
  end
end
