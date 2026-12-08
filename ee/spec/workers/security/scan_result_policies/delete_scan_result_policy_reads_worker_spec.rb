# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::DeleteScanResultPolicyReadsWorker, feature_category: :security_policy_management do
  describe '#perform' do
    let_it_be(:configuration) { create(:security_orchestration_policy_configuration) }
    let_it_be(:read) { create(:scan_result_policy_read, security_orchestration_policy_configuration: configuration) }
    let_it_be_with_reload(:policy) do
      create(:security_policy, security_orchestration_policy_configuration: configuration)
    end

    subject(:perform) { described_class.new.perform(configuration_id) }

    context 'with existing configuration' do
      let(:configuration_id) { configuration.id }

      it 'deletes scan result policy reads' do
        expect { perform }.to change { Security::ScanResultPolicyRead.exists?(read.id) }.from(true).to(false)
      end

      it 'schedules deletion of associated security policies' do
        expect(Security::DeleteSecurityPolicyWorker).to receive(:perform_async).with(policy.id)

        perform
      end

      it 'soft-deletes the security policies', :aggregate_failures do
        perform

        expect(policy.reload).to be_deleted
        expect(policy.enabled).to be(false)
      end

      context 'when deleting the scan result policy reads fails' do
        before do
          allow_next_found_instance_of(Security::OrchestrationPolicyConfiguration) do |policy_configuration|
            allow(policy_configuration).to receive(:delete_scan_result_policy_reads)
              .and_raise(ActiveRecord::QueryCanceled)
          end
        end

        it 'has already soft-deleted the security policies' do
          expect { perform }.to raise_error(ActiveRecord::QueryCanceled)

          expect(policy.reload).to be_deleted
        end
      end

      context 'when a security policy is already soft-deleted' do
        let_it_be(:deleted_policy) do
          create(:security_policy, :deleted, security_orchestration_policy_configuration: configuration,
            enabled: false)
        end

        it 'keeps its index and schedules its deletion', :aggregate_failures do
          expect(Security::DeleteSecurityPolicyWorker).to receive(:perform_async).with(policy.id)
          expect(Security::DeleteSecurityPolicyWorker).to receive(:perform_async).with(deleted_policy.id)

          expect { perform }.not_to change { deleted_policy.reload.policy_index }
          expect(policy.reload.policy_index).to eq(-2)
        end
      end

      # The deletion holds no transaction, so only the soft-delete stops a later sync from linking the policy again
      context 'when a policy sync runs while a security policy is deleted' do
        let_it_be(:approval_policy_rule) { create(:approval_policy_rule, security_policy: policy) }

        let(:project) { configuration.project }
        let(:resync_params) do
          { 'event' => { 'event_type' => 'Security::PolicyResyncEvent',
                         'data' => { 'security_policy_id' => policy.id } } }
        end

        # Merge request rules synced from re-created rules would outlive the policy rule deletion
        it 'does not re-create the links or approval rules' do
          perform

          recreated = nil
          allow_next_found_instance_of(Security::Policy) do |security_policy|
            allow(security_policy).to receive(:delete_policy_violations).and_wrap_original do |method|
              Security::SyncProjectPolicyWorker.new.perform(project.id, policy.id, {}, resync_params)
              recreated = {
                links: Security::ApprovalPolicyRuleProjectLink.for_policy_rules(approval_policy_rule).count,
                project_rules: ApprovalProjectRule.where(approval_policy_rule_id: approval_policy_rule.id).count
              }

              method.call
            end
          end

          Security::DeleteSecurityPolicyWorker.new.perform(policy.id)

          expect(recreated).to eq(links: 0, project_rules: 0)
        end
      end
    end

    context 'with non-existing configuration' do
      let(:configuration_id) { non_existing_record_id }

      it 'does not delete scan result policy reads' do
        expect { perform }.not_to change { Security::ScanResultPolicyRead.count }
      end

      it 'does not schedule any policy deletions' do
        expect(Security::DeleteSecurityPolicyWorker).not_to receive(:perform_async)

        perform
      end
    end

    context 'with configuration having multiple policies' do
      let_it_be_with_reload(:policy2) do
        create(:security_policy, security_orchestration_policy_configuration: configuration, policy_index: 2)
      end

      let(:configuration_id) { configuration.id }

      it 'schedules deletion for all associated policies' do
        expect(Security::DeleteSecurityPolicyWorker).to receive(:perform_async).with(policy.id)
        expect(Security::DeleteSecurityPolicyWorker).to receive(:perform_async).with(policy2.id)

        perform
      end

      it 'soft-deletes all policies under different indexes' do
        perform

        indexes = [policy, policy2].map { |security_policy| security_policy.reload.policy_index }

        expect(indexes).to contain_exactly(-3, -4)
      end
    end

    context 'with configuration having no policies' do
      let(:configuration_without_policies) { create(:security_orchestration_policy_configuration) }
      let(:configuration_id) { configuration_without_policies.id }

      before do
        create(:scan_result_policy_read, security_orchestration_policy_configuration: configuration_without_policies)
      end

      it 'only deletes scan result policy reads' do
        expect(Security::DeleteSecurityPolicyWorker).not_to receive(:perform_async)

        expect { perform }.to change { configuration_without_policies.scan_result_policy_reads.count }.from(1).to(0)
      end
    end
  end
end
