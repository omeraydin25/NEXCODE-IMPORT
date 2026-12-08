# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::ApprovalPolicyApplicability, feature_category: :security_policy_management do
  describe '.applicable?' do
    let_it_be(:project) { create(:project) }

    subject { described_class.applicable?(project) }

    before do
      stub_licensed_features(security_orchestration_policies: true)
    end

    it { is_expected.to be(false) }

    context 'with an approval rule linked to an approval_policy_rule' do
      before do
        create(:approval_project_rule, :scan_finding, project: project,
          approval_policy_rule: create(:approval_policy_rule))
      end

      it { is_expected.to be(true) }

      context 'when no policy feature is available' do
        before do
          stub_licensed_features(security_orchestration_policies: false)
        end

        it { is_expected.to be(false) }
      end
    end

    context 'with an approval rule linked only to a scan_result_policy_read' do
      before do
        create(:approval_project_rule, :scan_finding, project: project,
          scan_result_policy_read: create(:scan_result_policy_read, project: project))
      end

      it { is_expected.to be(true) }
    end

    context 'with a policy-linked approval rule that is not report_approver' do
      before do
        create(:approval_project_rule, project: project, approval_policy_rule: create(:approval_policy_rule))
      end

      it { is_expected.to be(false) }
    end

    context 'with an approval rule not linked to a policy' do
      before do
        create(:approval_project_rule, project: project)
      end

      it { is_expected.to be(false) }
    end
  end
end
