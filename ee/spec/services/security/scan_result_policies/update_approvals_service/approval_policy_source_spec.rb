# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::UpdateApprovalsService, feature_category: :security_policy_management do # rubocop:disable RSpec/SpecFilePathFormat -- split from update_approvals_service_spec.rb by topic
  describe '#execute' do
    include_context 'with update approvals service execute setup'

    context 'when approval rule has no approval_policy_source' do
      before do
        report_approver_rule.update!(scan_result_policy_read: nil, approval_policy_rule: nil)
      end

      it 'evaluates without error' do
        expect { execute }.not_to raise_error
      end
    end

    context 'when approval rule is backed by approval_policy_rule' do
      include_context 'with approval rule backed by approval_policy_rule'
      include_context 'with divergent vulnerability_age across approval_policy_source'

      let(:approval_policy_source_read) { scan_result_policy_read }
      let(:approval_policy_source_rule) { report_approver_rule }

      it 'queries vulnerabilities using vulnerability_age from approval_policy_rule content' do
        expect(Security::ScanResultPolicies::VulnerabilitiesCountService)
          .to receive(:new)
          .with(hash_including(vulnerability_age: { operator: :greater_than, interval: :day, value: 10 }))
          .at_least(:once).and_call_original

        execute
      end
    end
  end

  describe 'when approval rule has no approval_policy_source' do
    let_it_be_with_reload(:project) { create(:project, :repository) }
    let_it_be(:merge_request) { create(:merge_request, source_project: project) }
    let_it_be(:pipeline) { create(:ee_ci_pipeline, :success, project: project) }

    let_it_be(:rule) do
      create(:report_approver_rule, :scan_finding,
        merge_request: merge_request,
        approvals_required: 1,
        scanners: %w[dependency_scanning],
        scan_result_policy_read: nil,
        approval_policy_rule: nil)
    end

    let(:service) { described_class.new(merge_request: merge_request, pipeline: pipeline) }

    it 'fail_open? returns nil' do
      expect(service.send(:fail_open?, rule)).to be_nil
    end

    it 'vulnerabilities_count_for_uuids handles nil vulnerability_age' do
      expect { service.send(:vulnerabilities_count_for_uuids, [], rule) }.not_to raise_error
    end
  end
end
