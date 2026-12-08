# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::UpdateApprovalsService, feature_category: :security_policy_management do # rubocop:disable RSpec/SpecFilePathFormat -- split from update_approvals_service_spec.rb by topic
  describe '#scan_missing?' do
    let(:scanners) { %w[dependency_scanning] }

    let_it_be_with_reload(:project) { create(:project, :repository) }
    let_it_be_with_refind(:merge_request) { create(:merge_request, source_project: project) }
    let_it_be(:pipeline) do
      create(:ee_ci_pipeline, :success, :with_dependency_scanning_report, project: project,
        ref: merge_request.source_branch, sha: merge_request.diff_head_sha)
    end

    let_it_be_with_refind(:target_pipeline) do
      create(:ee_ci_pipeline, :success, :with_dependency_scanning_report, project: project,
        ref: merge_request.target_branch, sha: merge_request.diff_base_sha)
    end

    let_it_be_with_refind(:source_scan) do
      create(:security_scan, :succeeded, project: project, pipeline: pipeline, scan_type: 'dependency_scanning')
    end

    let_it_be_with_refind(:target_scan) do
      create(:security_scan, :succeeded,
        project: project,
        pipeline: target_pipeline,
        scan_type: 'dependency_scanning')
    end

    let!(:approval_rule) do
      create(:report_approver_rule, :scan_finding, merge_request: merge_request, scanners: scanners)
    end

    subject(:scan_missing?) do
      described_class.new(merge_request: merge_request, pipeline: pipeline).scan_missing?(approval_rule)
    end

    context 'with both source and target pipeline scans present' do
      it { is_expected.to be(false) }
    end

    context 'with only source pipeline scan' do
      before do
        target_scan.destroy!
      end

      it { is_expected.to be(false) }
    end

    context 'with only target pipeline scan' do
      before do
        source_scan.destroy!
      end

      it { is_expected.to be(true) }
    end

    context 'when not all scanners enforced by the policy are present in the pipeline' do
      let(:scanners) { %w[dependency_scanning container_scanning] }

      # The stricter enforcement could impact existing policies, mainly with `scanners: []`.
      # For now, we don't block. See more in https://gitlab.com/groups/gitlab-org/-/epics/14119.
      it { is_expected.to be(false) }
    end

    context 'without any scans in the source or target pipeline' do
      before do
        target_scan.destroy!
        source_scan.destroy!
      end

      it { is_expected.to be(false) }
    end
  end
end
