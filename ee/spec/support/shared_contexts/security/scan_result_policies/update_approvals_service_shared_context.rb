# frozen_string_literal: true

RSpec.shared_context 'with update approvals service execute setup' do
  let(:scanners) { %w[dependency_scanning] }
  let(:vulnerabilities_allowed) { 1 }
  let(:severity_levels) { %w[high unknown] }
  let(:vulnerability_states) { %w[detected new_needs_triage new_dismissed] }
  let(:approvals_required) { 2 }

  let_it_be_with_reload(:project) { create(:project, :repository) }
  let_it_be(:uuids) { Array.new(5) { SecureRandom.uuid } }
  let_it_be(:scanner) { create(:vulnerabilities_scanner, project: project) }
  let_it_be_with_refind(:merge_request) do
    create(:merge_request, source_project: project, target_project: project,
      source_branch: 'feature', target_branch: 'master')
  end

  let_it_be(:pipeline) do
    create(:ee_ci_pipeline, :success, :with_dependency_scanning_report, project: project,
      ref: merge_request.source_branch, sha: merge_request.diff_head_sha)
  end

  let_it_be_with_refind(:target_pipeline) do
    create(:ee_ci_pipeline, :success, :with_dependency_scanning_report, project: project,
      ref: merge_request.target_branch, sha: merge_request.diff_base_sha)
  end

  let_it_be(:ds_build) do
    create(:ci_build, :success, name: 'ds_1', pipeline: pipeline, project: project)
  end

  let_it_be(:pipeline_scan) do
    create(:security_scan, :succeeded, project: project, build: ds_build, scan_type: 'dependency_scanning')
  end

  let_it_be(:scan_artifact) do
    create(:ee_ci_job_artifact, :dependency_scanning, job: ds_build, project: project)
  end

  let_it_be(:target_scan) do
    create(:security_scan, :succeeded,
      project: project,
      pipeline: target_pipeline,
      scan_type: 'dependency_scanning'
    )
  end

  let_it_be(:pipeline_findings) do
    uuids.map do |uuid|
      create(:security_finding, scan: pipeline_scan, scanner: scanner, severity: 'high', uuid: uuid)
    end
  end

  let_it_be_with_reload(:scan_result_policy_read) do
    create(:scan_result_policy_read, :with_approval_policy_rule, project: project)
  end

  let(:last_violation) { merge_request.scan_result_policy_violations.last }

  let!(:report_approver_rule) do
    create(:report_approver_rule, :scan_finding,
      merge_request: merge_request,
      approvals_required: approvals_required,
      scanners: scanners,
      vulnerabilities_allowed: vulnerabilities_allowed,
      severity_levels: severity_levels,
      vulnerability_states: vulnerability_states,
      scan_result_policy_read: scan_result_policy_read,
      approval_policy_rule: scan_result_policy_read.approval_policy_rule
    )
  end

  let(:service) { described_class.new(merge_request: merge_request, pipeline: pipeline) }

  before do
    allow(pipeline).to receive(:can_store_security_reports?).and_return(true)
    allow_next_found_instance_of(Ci::Pipeline) do |instance|
      allow(instance).to receive(:can_store_security_reports?).and_return(true)
    end
  end

  subject(:execute) { service.execute }

  shared_examples_for 'does not update approvals_required' do
    it 'leaves the report approver rule approvals_required unchanged' do
      expect do
        execute
      end.not_to change { report_approver_rule.reload.approvals_required }
    end
  end

  shared_examples_for 'sets approvals_required to 0' do
    it 'changes the report approver rule approvals_required from 2 to 0' do
      expect do
        execute
      end.to change { report_approver_rule.reload.approvals_required }.from(2).to(0)
    end
  end
end
