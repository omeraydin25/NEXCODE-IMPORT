# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::DeleteSecurityPolicyWorker, feature_category: :security_policy_management do
  describe '#perform' do
    let_it_be(:policy) { create(:security_policy) }
    let_it_be(:approval_policy_rule) { create(:approval_policy_rule, security_policy: policy) }
    let_it_be(:license_policy) { create(:software_license_policy, approval_policy_rule: approval_policy_rule) }
    let_it_be(:violation) { create(:scan_result_policy_violation, approval_policy_rule: approval_policy_rule) }

    let_it_be(:approval_project_rule) do
      create(:approval_project_rule,
        security_orchestration_policy_configuration: policy.security_orchestration_policy_configuration,
        approval_policy_rule_id: approval_policy_rule.id
      )
    end

    let_it_be(:approval_merge_request_rule) do
      create(:approval_merge_request_rule,
        security_orchestration_policy_configuration: policy.security_orchestration_policy_configuration,
        approval_policy_rule_id: approval_policy_rule.id
      )
    end

    let(:policy_id) { policy.id }

    subject(:perform) { described_class.new.perform(policy_id) }

    it_behaves_like 'an idempotent worker' do
      let(:job_args) { [policy_id] }
    end

    it_behaves_like 'policy metrics with logging', described_class::HISTOGRAM

    context 'when the policy type is scan execution policy' do
      let_it_be(:policy) { create(:security_policy, :scan_execution_policy) }
      let_it_be(:scan_execution_policy_rule) { create(:scan_execution_policy_rule, security_policy: policy) }

      it 'deletes the security policy and associated records' do
        expect { perform }.to change { Security::ScanExecutionPolicyRule.count }.by(-1)
          .and change { Security::Policy.count }.by(-1)
      end
    end

    context 'when the policy type is pipeline_execution_schedule_policy' do
      let_it_be(:policy) { create(:security_policy, :pipeline_execution_schedule_policy) }
      let_it_be(:schedule) { create(:security_pipeline_execution_project_schedule, security_policy: policy) }

      before do
        allow_next_found_instance_of(Security::Policy) do |security_policy|
          allow(security_policy).to receive(:delete)
        end
      end

      it 'deletes the security policy and associated records' do
        expect { perform }.to change { Security::PipelineExecutionProjectSchedule.count }.by(-1)
      end
    end

    context 'when the security policy exists' do
      it 'deletes the security policy and associated records' do
        expect { perform }.to change { ApprovalProjectRule.count }.by(-1)
          .and change { ApprovalMergeRequestRule.count }.by(-1)
          .and change { Security::ScanResultPolicyViolation.count }.by(-1)
          .and change { SoftwareLicensePolicy.count }.by(-1)
          .and change { Security::ApprovalPolicyRule.count }.by(-1)
          .and change { Security::Policy.count }.by(-1)
      end

      # Concurrent policy syncs update these rows, so the deletion must not hold their locks until the end
      context 'when a step fails after the approval rules are deleted' do
        before do
          calls = 0
          allow_next_found_instance_of(Security::Policy) do |security_policy|
            allow(security_policy).to receive(:delete_policy_violations).and_wrap_original do |method|
              calls += 1
              raise ActiveRecord::QueryCanceled if calls == 1

              method.call
            end
          end
        end

        it 'keeps the approval rules it already deleted', :aggregate_failures do
          expect { perform }.to raise_error(ActiveRecord::QueryCanceled)

          expect(ApprovalProjectRule).not_to exist(approval_project_rule.id)
          expect(ApprovalMergeRequestRule).not_to exist(approval_merge_request_rule.id)
          expect(Security::ScanResultPolicyViolation).to exist(violation.id)
          expect(Security::ApprovalPolicyRule).to exist(approval_policy_rule.id)
          expect(Security::Policy).to exist(policy.id)
        end

        it 'deletes the remaining records on retry', :aggregate_failures do
          expect { perform }.to raise_error(ActiveRecord::QueryCanceled)
            .and change { ApprovalProjectRule.exists?(approval_project_rule.id) }.to(false)

          described_class.new.perform(policy_id)

          expect(Security::ScanResultPolicyViolation).not_to exist(violation.id)
          expect(SoftwareLicensePolicy).not_to exist(license_policy.id)
          expect(Security::ApprovalPolicyRule).not_to exist(approval_policy_rule.id)
          expect(Security::Policy).not_to exist(policy.id)
        end
      end

      context 'when deleting a batch of scan result policy reads fails' do
        let_it_be(:reads) do
          create_list(:scan_result_policy_read, 2, approval_policy_rule: approval_policy_rule,
            security_orchestration_policy_configuration: policy.security_orchestration_policy_configuration)
        end

        before do
          stub_const('Security::Policy::SCAN_RESULT_POLICY_READS_DELETE_BATCH_SIZE', 1)

          calls = 0
          allow(Security::ScanResultPolicyRead).to receive(:id_in).and_wrap_original do |method, *args|
            calls += 1
            raise ActiveRecord::QueryCanceled if calls == 2

            method.call(*args)
          end
        end

        it 'keeps the deleted batch and deletes the remaining records on retry', :aggregate_failures do
          expect { perform }.to raise_error(ActiveRecord::QueryCanceled)
            .and change { Security::ScanResultPolicyRead.where(id: reads).count }.from(2).to(1)
          expect(Security::ApprovalPolicyRule).to exist(approval_policy_rule.id)

          described_class.new.perform(policy_id)

          expect(Security::ScanResultPolicyRead.where(id: reads)).to be_empty
          expect(Security::ApprovalPolicyRule).not_to exist(approval_policy_rule.id)
          expect(Security::Policy).not_to exist(policy.id)
        end
      end
    end

    context 'when the security policy does not exist' do
      let(:policy_id) { non_existing_record_id }

      it 'does not perform any deletes' do
        expect { perform }.not_to change { Security::Policy.count }
      end
    end
  end
end
