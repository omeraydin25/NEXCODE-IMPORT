# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::Security::SyncPolicyWorker, feature_category: :security_policy_management do
  include_context 'with default organization security policy configuration'

  let_it_be(:project) { create(:project) }
  let_it_be(:policy_configuration) { create(:security_orchestration_policy_configuration, project: project) }
  let_it_be_with_reload(:policy) do
    create(:security_policy, security_orchestration_policy_configuration: policy_configuration)
  end

  shared_examples_for 'does not trigger SyncPipelineExecutionPolicyMetadataWorker' do
    it 'does not trigger SyncPipelineExecutionPolicyMetadataWorker' do
      expect(::Security::SyncPipelineExecutionPolicyMetadataWorker).not_to receive(:perform_async)

      handle_event
    end
  end

  shared_examples_for 'triggers SyncPipelineExecutionPolicyMetadataWorker' do
    let_it_be_with_reload(:config_project) { create(:project) }
    let_it_be(:policy_user) { create(:user) }
    let_it_be(:policy) do
      create(:security_policy, :pipeline_execution_policy,
        security_orchestration_policy_configuration: policy_configuration)
    end

    before do
      create(:security_pipeline_execution_policy_config_link, project: config_project, security_policy: policy)

      allow_next_found_instance_of(Security::OrchestrationPolicyConfiguration) do |configuration|
        allow(configuration).to receive(:policy_last_updated_by).and_return(policy_user)
      end
    end

    it 'calls Security::SyncPipelineExecutionPolicyMetadataWorker' do
      expect(::Security::SyncPipelineExecutionPolicyMetadataWorker)
        .to receive(:perform_async).with(config_project.id, policy_user.id, policy.content['content'], [policy.id])
      handle_event
    end

    context 'when policy is not a pipeline execution policy' do
      let_it_be(:policy) do
        create(:security_policy, :scan_execution_policy,
          security_orchestration_policy_configuration: policy_configuration)
      end

      it_behaves_like 'does not trigger SyncPipelineExecutionPolicyMetadataWorker'
    end

    context 'when config project does not exist' do
      before do
        config_project.destroy!
      end

      it_behaves_like 'does not trigger SyncPipelineExecutionPolicyMetadataWorker'
    end
  end

  shared_examples_for 'calls ComplianceFrameworks::SyncService' do
    it 'calls ComplianceFrameworks::SyncService' do
      expect(Security::SecurityOrchestrationPolicies::ComplianceFrameworks::SyncService)
        .to receive(:new)
        .with(security_policy: policy, policy_diff: nil)
        .and_return(instance_double(Security::SecurityOrchestrationPolicies::ComplianceFrameworks::SyncService,
          execute: true))

      handle_event
    end
  end

  shared_examples 'syncs projects' do
    it 'calls Security::SyncProjectPolicyWorker with batching and delays' do
      expect(::Security::SyncProjectPolicyWorker)
        .to receive(:bulk_perform_in_with_contexts)
        .with(
          1.second,
          match_array(project_ids),
          arguments_proc: kind_of(Proc),
          context_proc: kind_of(Proc)
        )

      handle_event
    end
  end

  shared_examples 'batches projects correctly' do |batch_count, batch_sizes|
    it 'batches projects and applies delays' do
      expect(::Security::SyncProjectPolicyWorker).to receive(:bulk_perform_in_with_contexts)
        .exactly(batch_count).times.and_call_original

      handle_event
    end

    it 'distributes projects across batches correctly' do
      batches = []

      allow(::Security::SyncProjectPolicyWorker).to receive(:bulk_perform_in_with_contexts) do |_delay, batch, **_|
        batches << batch
      end

      handle_event

      batch_sizes.each_with_index do |size, index|
        expect(batches[index].size).to eq(size)
      end
    end
  end

  context 'when event is Security::PolicyDeletedEvent' do
    let(:policy_deleted_event) do
      Security::PolicyDeletedEvent.new(data: { security_policy_id: policy.id })
    end

    it_behaves_like 'subscribes to event' do
      let(:event) { policy_deleted_event }
    end

    it 'calls Security::DeleteSecurityPolicyWorker' do
      expect(::Security::DeleteSecurityPolicyWorker).to receive(:perform_async).with(policy.id)

      described_class.new.handle_event(policy_deleted_event)
    end
  end

  context 'when event is Security::PolicyCreatedEvent' do
    let(:policy_created_event) { Security::PolicyCreatedEvent.new(data: { security_policy_id: policy.id }) }

    subject(:handle_event) { described_class.new.handle_event(policy_created_event) }

    it_behaves_like 'subscribes to event' do
      let(:event) { policy_created_event }
    end

    context 'with single project' do
      let(:project_ids) { [project.id] }

      it_behaves_like 'syncs projects'
    end

    it_behaves_like 'calls ComplianceFrameworks::SyncService'

    context 'when policy is disabled' do
      before do
        policy.update!(enabled: false)
      end

      it 'does not call Security::SyncProjectPolicyWorker' do
        expect(::Security::SyncProjectPolicyWorker).not_to receive(:bulk_perform_async_with_contexts)

        handle_event
      end
    end

    context 'when the policy was created by a policy configuration assignment' do
      let(:policy_created_event) do
        Security::PolicyCreatedEvent.new(data: { security_policy_id: policy.id, triggered_by_assign: true })
      end

      it_behaves_like 'calls ComplianceFrameworks::SyncService'
      it_behaves_like 'triggers SyncPipelineExecutionPolicyMetadataWorker'

      it 'leaves the project sync to SyncPolicyConfigurationWorker' do
        expect(::Security::SyncProjectPolicyWorker).not_to receive(:bulk_perform_in_with_contexts)

        handle_event
      end
    end

    context 'when policy_configuration is scoped to a namespace with multiple projects' do
      let_it_be(:namespace) { create(:namespace) }
      let(:project_ids) { [project1.id, project2.id] }
      let_it_be(:project1) { create(:project, namespace: namespace) }
      let_it_be(:project2) { create(:project, namespace: namespace) }
      let_it_be(:policy_configuration) do
        create(:security_orchestration_policy_configuration, namespace: namespace, project: nil)
      end

      let_it_be(:policy) { create(:security_policy, security_orchestration_policy_configuration: policy_configuration) }

      before do
        stub_csp_group(nil)
      end

      it_behaves_like 'syncs projects'
      it_behaves_like 'tracks the policy sync fan-out' do
        let(:expected_fanout) do
          { trigger: 'policy_created', configuration_id: policy_configuration.id, policy_count: 1,
            projects_enqueued: 2, jobs_enqueued: 2 }
        end
      end
    end

    it_behaves_like 'triggers SyncPipelineExecutionPolicyMetadataWorker'
  end

  context 'when event is Security::PolicyUpdatedEvent' do
    let(:event_payload) do
      {
        security_policy_id: policy.id,
        diff: { enabled: { from: false, to: true } },
        rules_diff: { created: [], updated: [], deleted: [] }
      }
    end

    let(:policy_updated_event) { Security::PolicyUpdatedEvent.new(data: event_payload) }

    subject(:handle_event) { described_class.new.handle_event(policy_updated_event) }

    it_behaves_like 'subscribes to event' do
      let(:event) { policy_updated_event }
    end

    context 'with single project' do
      let(:project_ids) { [project.id] }

      it_behaves_like 'syncs projects'
    end

    context 'when policy_configuration is scoped to a namespace with multiple projects' do
      let_it_be(:namespace) { create(:namespace) }
      let(:project_ids) { [project1.id, project2.id] }
      let_it_be(:project1) { create(:project, namespace: namespace) }
      let_it_be(:project2) { create(:project, namespace: namespace) }
      let_it_be(:policy_configuration) do
        create(:security_orchestration_policy_configuration, namespace: namespace, project: nil)
      end

      let_it_be(:policy) { create(:security_policy, security_orchestration_policy_configuration: policy_configuration) }

      before do
        stub_csp_group(nil)
      end

      it_behaves_like 'syncs projects'
      it_behaves_like 'tracks the policy sync fan-out' do
        let(:expected_fanout) do
          { trigger: 'policy_updated', configuration_id: policy_configuration.id, policy_count: 1,
            projects_enqueued: 2, jobs_enqueued: 2 }
        end
      end
    end

    context 'when policy actions is changed' do
      let(:event_payload) do
        {
          security_policy_id: policy.id,
          diff: { actions: {
            from: [{ type: 'require_approval', approvals_required: 1, user_approvers: %w[owner] }],
            to: [{ type: 'require_approval', approvals_required: 1, role_approvers: %w[owner] }]
          } },
          rules_diff: { created: [], updated: [], deleted: [] }
        }
      end

      let(:project_ids) { [project.id] }

      it_behaves_like 'syncs projects'
    end

    context 'when policy scope changed' do
      let(:event_payload) do
        {
          security_policy_id: policy.id,
          diff: { policy_scope: { from: {}, to: { projects: { excluding: [{ id: project.id }] } } } },
          rules_diff: { created: [], updated: [], deleted: [] }
        }
      end

      let(:project_ids) { [project.id] }

      it_behaves_like 'syncs projects'

      it 'calls ComplianceFrameworks::SyncService with policy_diff' do
        expect(Security::SecurityOrchestrationPolicies::ComplianceFrameworks::SyncService)
          .to receive(:new)
          .with(
            security_policy: policy,
            policy_diff: kind_of(Security::SecurityOrchestrationPolicies::PolicyDiff::Diff)
          )
          .and_return(instance_double(Security::SecurityOrchestrationPolicies::ComplianceFrameworks::SyncService,
            execute: true))

        handle_event
      end
    end

    context 'when the policy is scoped to a list of projects' do
      let_it_be(:namespace) { create(:namespace) }
      let_it_be(:project1) { create(:project, namespace: namespace) }
      let_it_be(:project2) { create(:project, namespace: namespace) }
      let_it_be(:unlisted_project) { create(:project, namespace: namespace) }
      let_it_be(:other_namespace_project) { create(:project) }
      let_it_be(:policy_configuration) do
        create(:security_orchestration_policy_configuration, namespace: namespace, project: nil)
      end

      let_it_be_with_reload(:policy) do
        create(:security_policy, security_orchestration_policy_configuration: policy_configuration)
      end

      let(:old_scope) { { projects: { including: [{ id: project1.id }] } } }
      let(:new_scope) { { projects: { including: [{ id: project2.id }, { id: other_namespace_project.id }] } } }
      let(:diff) { { policy_scope: { from: old_scope, to: new_scope } } }
      let(:rules_diff) { { created: [], updated: [], deleted: [] } }
      let(:event_payload) { { security_policy_id: policy.id, diff: diff, rules_diff: rules_diff } }

      let(:all_project_ids) { [project1.id, project2.id, unlisted_project.id] }
      let(:project_ids) { [project1.id, project2.id] }

      before do
        stub_csp_group(nil)
        policy.update!(scope: new_scope)
      end

      it_behaves_like 'syncs projects'

      context 'when the scope did not change' do
        let(:diff) { { enabled: { from: false, to: true } } }
        let(:project_ids) { [project2.id] }

        it_behaves_like 'syncs projects'
      end

      context 'when only a rule changed' do
        let(:diff) { {} }
        let(:rules_diff) do
          { created: [], updated: [{ id: non_existing_record_id, from: {}, to: {} }], deleted: [] }
        end

        let(:project_ids) { [project2.id] }

        it_behaves_like 'syncs projects'
      end

      context 'when only the policy index changed' do
        let(:diff) { { policy_index: { from: 0, to: 1 } } }
        let(:project_ids) { [project2.id] }

        it_behaves_like 'syncs projects'
      end

      context 'when the new scope lists compliance frameworks' do
        let(:new_scope) { { compliance_frameworks: [{ id: non_existing_record_id }] } }
        let(:project_ids) { all_project_ids }

        it_behaves_like 'syncs projects'
      end

      context 'when the old scope only excludes projects' do
        let(:old_scope) { { projects: { excluding: [{ id: project1.id }] } } }
        let(:project_ids) { all_project_ids }

        it_behaves_like 'syncs projects'
      end

      context 'when the policy had no scope' do
        let(:old_scope) { nil }
        let(:project_ids) { all_project_ids }

        it_behaves_like 'syncs projects'
      end

      context 'when the old scope lists groups' do
        let(:old_scope) { { groups: { including: [{ id: namespace.id }] } } }
        let(:project_ids) { all_project_ids }

        it_behaves_like 'syncs projects'
      end

      context 'when an unlisted project is linked to the policy' do
        let(:project_ids) { all_project_ids }

        before do
          create(:security_policy_project_link, project: unlisted_project, security_policy: policy)
        end

        it_behaves_like 'syncs projects'
      end

      context 'when no listed project belongs to the configuration' do
        let(:old_scope) { { projects: { including: [{ id: other_namespace_project.id }] } } }
        let(:new_scope) { old_scope }

        it 'does not call Security::SyncProjectPolicyWorker' do
          expect(::Security::SyncProjectPolicyWorker).not_to receive(:bulk_perform_in_with_contexts)

          handle_event
        end

        it 'does not log a fan-out' do
          expect(Gitlab::AppJsonLogger).not_to receive(:info).with(hash_including(trigger: 'policy_updated'))

          handle_event
        end
      end

      context 'when the scope uses match_mode any' do
        let(:new_scope) { { match_mode: 'any', projects: { including: [{ id: project2.id }] } } }
        let(:project_ids) { all_project_ids }

        it_behaves_like 'syncs projects'
      end
    end

    context 'when policy_scope does not change' do
      let(:event_payload) do
        {
          security_policy_id: policy.id,
          diff: { name: { from: 'Old', to: 'new' } },
          rules_diff: { created: [], updated: [], deleted: [] }
        }
      end

      it 'does not call ComplianceFrameworks::SyncService' do
        expect(Security::SecurityOrchestrationPolicies::ComplianceFrameworks::SyncService)
          .not_to receive(:new)

        handle_event
      end
    end

    context 'when only the policy index changed' do
      let(:event_payload) do
        {
          security_policy_id: policy.id,
          diff: { policy_index: { from: 0, to: 1 } },
          rules_diff: { created: [], updated: [], deleted: [] }
        }
      end

      let(:project_ids) { [project.id] }

      context 'with an approval policy' do
        it_behaves_like 'syncs projects'
      end

      context 'with a pipeline execution schedule policy' do
        let_it_be(:policy) do
          create(:security_policy, :pipeline_execution_schedule_policy,
            security_orchestration_policy_configuration: policy_configuration)
        end

        it 'does not sync projects' do
          expect(::Security::SyncProjectPolicyWorker).not_to receive(:bulk_perform_in_with_contexts)

          handle_event
        end
      end
    end

    context 'when policy changes does not need refresh' do
      let(:event_payload) do
        {
          security_policy_id: policy.id,
          diff: { name: { from: 'Old', to: 'new' } },
          rules_diff: { created: [], updated: [], deleted: [] }
        }
      end

      it 'does not call Security::SyncProjectPolicyWorker' do
        expect(::Security::SyncProjectPolicyWorker).not_to receive(:bulk_perform_async_with_contexts)

        handle_event
      end
    end

    it_behaves_like 'triggers SyncPipelineExecutionPolicyMetadataWorker' do
      let(:event_payload) do
        {
          security_policy_id: policy.id,
          diff: { content: { from: 'a', to: 'b' } },
          rules_diff: { created: [], updated: [], deleted: [] }
        }
      end

      context 'when content is not changed' do
        let(:event_payload) do
          {
            security_policy_id: policy.id,
            diff: { name: { from: 'a', to: 'b' } },
            rules_diff: { created: [], updated: [], deleted: [] }
          }
        end

        it_behaves_like 'does not trigger SyncPipelineExecutionPolicyMetadataWorker'
      end
    end
  end

  context 'when event is Security::PolicyResyncEvent' do
    let(:policy_resync_event) { Security::PolicyResyncEvent.new(data: { security_policy_id: policy.id }) }

    subject(:handle_event) { described_class.new.handle_event(policy_resync_event) }

    context 'with single project' do
      let(:project_ids) { [project.id] }

      it_behaves_like 'syncs projects'
      it_behaves_like 'tracks the policy sync fan-out' do
        let(:expected_fanout) do
          { trigger: 'policy_resync', configuration_id: policy_configuration.id, policy_count: 1,
            projects_enqueued: 1, jobs_enqueued: 1 }
        end
      end
    end

    it_behaves_like 'calls ComplianceFrameworks::SyncService'

    it_behaves_like 'triggers SyncPipelineExecutionPolicyMetadataWorker' do
      subject(:handle_event) { described_class.new.handle_event(policy_resync_event) }
    end

    context 'when policy is disabled' do
      before do
        policy.update!(enabled: false)
      end

      it 'does not call Security::SyncProjectPolicyWorker' do
        expect(::Security::SyncProjectPolicyWorker).not_to receive(:bulk_perform_async_with_contexts)

        handle_event
      end

      it 'does not call ComplianceFrameworks::SyncService' do
        expect(Security::SecurityOrchestrationPolicies::ComplianceFrameworks::SyncService).not_to receive(:new)

        handle_event
      end

      it 'does not call SyncPipelineExecutionPolicyMetadataWorker' do
        expect(::Security::SyncPipelineExecutionPolicyMetadataWorker).not_to receive(:perform_async)

        handle_event
      end
    end
  end

  describe 'batching and delays for large number of projects' do
    let(:policy_created_event) { Security::PolicyCreatedEvent.new(data: { security_policy_id: policy.id }) }

    subject(:handle_event) { described_class.new.handle_event(policy_created_event) }

    context 'when policy_configuration affects more than BATCH_SIZE projects' do
      let_it_be(:namespace) { create(:namespace) }
      let_it_be(:projects) { create_list(:project, 4, namespace: namespace) }
      let_it_be(:policy_configuration) do
        create(:security_orchestration_policy_configuration, namespace: namespace, project: nil)
      end

      let_it_be(:policy) do
        create(:security_policy, security_orchestration_policy_configuration: policy_configuration)
      end

      before do
        stub_csp_group(nil)
        stub_const("#{described_class}::BATCH_SIZE", 3)
      end

      it_behaves_like 'batches projects correctly', 2, [3, 1]
    end

    context 'when policy_configuration affects fewer projects than BATCH_SIZE' do
      let_it_be(:namespace) { create(:namespace) }
      let_it_be(:projects) { create_list(:project, 2, namespace: namespace) }
      let_it_be(:policy_configuration) do
        create(:security_orchestration_policy_configuration, namespace: namespace, project: nil)
      end

      let_it_be(:policy) do
        create(:security_policy, security_orchestration_policy_configuration: policy_configuration)
      end

      before do
        stub_csp_group(nil)
        stub_const("#{described_class}::BATCH_SIZE", 3)
      end

      it 'creates a single batch with 1 second delay' do
        expect(::Security::SyncProjectPolicyWorker)
          .to receive(:bulk_perform_in_with_contexts)
          .once
          .with(1.second, match_array(projects.map(&:id)), arguments_proc: kind_of(Proc), context_proc: kind_of(Proc))

        handle_event
      end
    end
  end
end
