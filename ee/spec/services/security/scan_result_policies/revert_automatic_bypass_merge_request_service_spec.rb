# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::RevertAutomaticBypassMergeRequestService, feature_category: :security_policy_management do
  let_it_be(:project) { create(:project, :repository) }
  let_it_be(:user) { create(:user) }
  let_it_be(:merge_request) { create(:merge_request, source_project: project) }
  let_it_be(:other_merge_request) { create(:merge_request, source_project: project, source_branch: 'feature-2') }
  let_it_be(:security_policy) { create(:security_policy, :approval_policy, linked_projects: [project]) }
  let_it_be(:other_security_policy) { create(:security_policy, :approval_policy, linked_projects: [project]) }

  let!(:automatic_event) do
    create(:approval_policy_merge_request_bypass_event,
      project: project, merge_request: merge_request, security_policy: security_policy,
      merge_request_diff: merge_request.merge_request_diff)
  end

  let!(:manual_event) do
    create(:approval_policy_merge_request_bypass_event,
      project: project, merge_request: merge_request, security_policy: other_security_policy)
  end

  let!(:other_merge_request_event) do
    create(:approval_policy_merge_request_bypass_event,
      project: project, merge_request: other_merge_request, security_policy: security_policy,
      merge_request_diff: other_merge_request.merge_request_diff)
  end

  let(:service) { described_class.new(merge_request: merge_request, current_user: user) }

  subject(:execute) { service.execute }

  before do
    stub_licensed_features(security_orchestration_policies: true)
  end

  context 'when automatic bypass is not available' do
    before do
      stub_feature_flags(merge_request_approval_policy_auto_bypass: false)
    end

    it 'returns an error' do
      expect(execute).to be_error
      expect(execute.reason).to eq(:not_available)
    end

    it 'does not delete bypass events' do
      expect { execute }.not_to change { Security::ApprovalPolicyMergeRequestBypassEvent.count }
    end
  end

  context 'when security_orchestration_policies is not licensed' do
    before do
      stub_licensed_features(security_orchestration_policies: false)
    end

    it 'returns an error without deleting events or notifying subscribers', :aggregate_failures do
      expect(Gitlab::Audit::Auditor).not_to receive(:audit)
      expect(GraphqlTriggers).not_to receive(:merge_request_approval_state_updated)
      expect(GraphqlTriggers).not_to receive(:merge_request_merge_status_updated)

      response = nil
      expect { response = execute }.not_to change { Security::ApprovalPolicyMergeRequestBypassEvent.count }

      expect(response).to be_error
      expect(response.reason).to eq(:not_available)
    end
  end

  context 'when automatic bypass is available' do
    it 'returns success with the reverted policies' do
      expect(execute).to be_success
      expect(execute.payload).to eq(merge_request: merge_request, security_policies: [security_policy])
    end

    it 'deletes only the automatic bypass events of the merge request' do
      execute

      expect(Security::ApprovalPolicyMergeRequestBypassEvent.all)
        .to contain_exactly(manual_event, other_merge_request_event)
    end

    it 'logs an audit event for each reverted policy' do
      expect(Gitlab::Audit::Auditor).to receive(:audit).once.with(
        name: 'security_policy_merge_request_automatic_bypass_reverted',
        author: user,
        scope: security_policy.security_policy_management_project,
        target: security_policy,
        message: "Automatic bypass of security policy #{security_policy.name} in merge request " \
          "(#{project.full_path}!#{merge_request.iid}) has been reverted",
        additional_details: {
          project_id: project.id,
          security_policy_name: security_policy.name,
          security_policy_id: security_policy.id,
          branch_name: merge_request.target_branch,
          merge_request_id: merge_request.id,
          merge_request_iid: merge_request.iid,
          merge_request_diff_id: merge_request.merge_request_diff.id
        }
      )

      execute
    end

    it_behaves_like 'triggers GraphQL subscription mergeRequestApprovalStateUpdated' do
      let(:action) { execute }
    end

    it_behaves_like 'triggers GraphQL subscription mergeRequestMergeStatusUpdated' do
      let(:action) { execute }
    end

    it 'does not cause N+1 queries when loading policy management projects' do
      allow(Gitlab::Audit::Auditor).to receive(:audit)
      allow(GraphqlTriggers).to receive(:merge_request_approval_state_updated)
      allow(GraphqlTriggers).to receive(:merge_request_merge_status_updated)

      execute

      automatic_event.dup.save!
      control = ActiveRecord::QueryRecorder.new(skip_cached: false) { service.execute }

      automatic_event.dup.save!
      create_list(:security_policy, 2, :approval_policy).each do |policy|
        create(:approval_policy_merge_request_bypass_event,
          project: project, merge_request: merge_request, security_policy: policy,
          merge_request_diff: merge_request.merge_request_diff)
      end

      expect { service.execute }.not_to exceed_all_query_limit(control)
    end

    context 'when automatic bypasses have already been reverted' do
      before do
        execute
      end

      it 'returns an error without deleting events or notifying subscribers', :aggregate_failures do
        expect(Gitlab::Audit::Auditor).not_to receive(:audit)
        expect(GraphqlTriggers).not_to receive(:merge_request_approval_state_updated)
        expect(GraphqlTriggers).not_to receive(:merge_request_merge_status_updated)

        response = nil
        expect { response = service.execute }.not_to change { Security::ApprovalPolicyMergeRequestBypassEvent.count }

        expect(response).to be_error
        expect(response.reason).to eq(:no_automatic_bypasses)
      end
    end

    context 'when multiple policies are automatically bypassed' do
      let_it_be(:another_security_policy) { create(:security_policy, :approval_policy, linked_projects: [project]) }

      let!(:another_automatic_event) do
        create(:approval_policy_merge_request_bypass_event,
          project: project, merge_request: merge_request, security_policy: another_security_policy,
          merge_request_diff: merge_request.merge_request_diff)
      end

      it 'reverts all of them' do
        expect(execute.payload[:security_policies]).to contain_exactly(security_policy, another_security_policy)
        expect(Security::ApprovalPolicyMergeRequestBypassEvent.all)
          .to contain_exactly(manual_event, other_merge_request_event)
      end

      it 'logs an audit event for each reverted policy' do
        expect(Gitlab::Audit::Auditor).to receive(:audit)
          .with(hash_including(target: security_policy)).once
        expect(Gitlab::Audit::Auditor).to receive(:audit)
          .with(hash_including(target: another_security_policy)).once

        execute
      end

      context 'when security_policy_ids is given' do
        let(:service) do
          described_class.new(merge_request: merge_request, current_user: user,
            security_policy_ids: [another_security_policy.id])
        end

        it 'reverts only the bypasses of those policies', :aggregate_failures do
          expect(execute.payload[:security_policies]).to contain_exactly(another_security_policy)
          expect(Security::ApprovalPolicyMergeRequestBypassEvent.all)
            .to contain_exactly(automatic_event, manual_event, other_merge_request_event)
        end
      end

      context 'when a policy is deleted after its bypass event is deleted' do
        before do
          allow(Security::Policy).to receive(:id_in).and_wrap_original do |original, *args|
            original.call(*args).id_not_in(security_policy.id)
          end
        end

        it 'reverts all bypass events but only audits the remaining policy', :aggregate_failures do
          expect(Gitlab::Audit::Auditor).to receive(:audit)
            .with(hash_including(target: another_security_policy)).once
          expect(Gitlab::Audit::Auditor).not_to receive(:audit)
            .with(hash_including(target: security_policy))

          expect(execute.payload[:security_policies]).to contain_exactly(another_security_policy)
          expect(Security::ApprovalPolicyMergeRequestBypassEvent.all)
            .to contain_exactly(manual_event, other_merge_request_event)
        end
      end
    end

    context 'when the merge request has no automatic bypass events' do
      let!(:automatic_event) { nil }

      it 'returns an error' do
        expect(execute).to be_error
        expect(execute.reason).to eq(:no_automatic_bypasses)
      end

      it 'does not delete bypass events' do
        expect { execute }.not_to change { Security::ApprovalPolicyMergeRequestBypassEvent.count }
      end

      it 'does not log an audit event' do
        expect(Gitlab::Audit::Auditor).not_to receive(:audit)

        execute
      end
    end
  end
end
