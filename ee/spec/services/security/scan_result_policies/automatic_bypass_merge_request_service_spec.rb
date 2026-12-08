# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::AutomaticBypassMergeRequestService, feature_category: :security_policy_management do
  include ProjectForksHelper

  let_it_be(:project) { create(:project, :repository) }
  let_it_be(:service_account) { create(:user, :service_account) }
  let_it_be(:bot_user) { create(:user, :project_bot) }
  let_it_be(:token) { create(:personal_access_token, user: bot_user) }
  let_it_be(:human) { create(:user) }

  let(:author) { service_account }

  let(:bypass_settings) { { service_accounts: [{ id: service_account.id }], access_tokens: [{ id: token.id }] } }

  let(:merge_request) { create(:merge_request, source_project: project, author: author) }
  let(:security_policy) { create_policy_with_rule(bypass_settings) }
  let(:security_policies) { [security_policy] }
  let(:policies_to_move) { [] }

  let(:service) do
    described_class.new(merge_request: merge_request, current_user: author, security_policies: security_policies,
      policies_to_move: policies_to_move)
  end

  subject(:execute) { service.execute }

  before do
    stub_licensed_features(security_orchestration_policies: true)
    security_policy
  end

  def create_policy_with_rule(settings, policy_index: 0)
    policy = create(:security_policy, linked_projects: [project], policy_index: policy_index,
      content: { bypass_settings: settings })
    policy_rule = create(:approval_policy_rule, security_policy: policy)
    create(:approval_merge_request_rule, merge_request: merge_request, approval_policy_rule: policy_rule)
    policy
  end

  shared_examples 'does not bypass' do |reason|
    it 'returns an error and creates no bypass event', :aggregate_failures do
      expect { execute }.not_to change { Security::ApprovalPolicyMergeRequestBypassEvent.count }

      expect(execute).to be_error
      expect(execute.reason).to eq(reason)
    end

    it 'does not audit a bypass' do
      expect(Gitlab::Audit::Auditor).not_to receive(:audit)

      execute
    end

    it 'does not process auto-merge' do
      merge_request.update_columns(auto_merge_enabled: true, merge_user_id: author.id)

      expect(AutoMergeProcessWorker).not_to receive(:perform_async)

      execute
    end

    it_behaves_like 'does not trigger GraphQL subscription mergeRequestApprovalStateUpdated' do
      let(:action) { execute }
    end

    it_behaves_like 'does not trigger GraphQL subscription mergeRequestMergeStatusUpdated' do
      let(:action) { execute }
    end
  end

  describe '#execute' do
    context 'when the author is a service account listed in bypass_settings' do
      it 'records a bypass event against the latest merge request diff', :aggregate_failures do
        expect { execute }.to change { Security::ApprovalPolicyMergeRequestBypassEvent.count }.by(1)

        expect(execute).to be_success
        expect(Security::ApprovalPolicyMergeRequestBypassEvent.last).to have_attributes(
          security_policy: security_policy,
          project: project,
          merge_request: merge_request,
          merge_request_diff: merge_request.merge_request_diff,
          user: service_account,
          reason: format(
            s_('SecurityOrchestration|Automatically bypassed by service account %{username} in ' \
              '%{project} according to security policy %{policy}'),
            username: service_account.username, project: project.full_path, policy: security_policy.name
          )
        )
      end

      it 'returns the bypassed policies' do
        expect(execute.payload).to eq(
          merge_request: merge_request, security_policies: [security_policy], refreshed_security_policies: []
        )
      end

      context 'when the merge request has several diffs' do
        let!(:latest_diff) { create(:merge_request_diff, merge_request: merge_request) }

        it 'records the bypass event against the latest diff' do
          expect(merge_request.reload.latest_merge_request_diff).to eq(latest_diff)

          execute

          expect(Security::ApprovalPolicyMergeRequestBypassEvent.last.merge_request_diff).to eq(latest_diff)
        end
      end

      it 'audits the bypass as a service account bypass' do
        expect(Gitlab::Audit::Auditor).to receive(:audit).with(
          hash_including(
            name: 'security_policy_merge_request_automatic_bypass',
            author: service_account,
            target: security_policy,
            message: match(/automatically bypassed by service account #{service_account.name}/),
            additional_details: hash_including(
              bypass_type: :service_account,
              service_account_id: service_account.id,
              merge_request_id: merge_request.id
            )
          )
        )

        execute
      end

      it_behaves_like 'triggers GraphQL subscription mergeRequestApprovalStateUpdated' do
        let(:action) { execute }
      end

      it_behaves_like 'triggers GraphQL subscription mergeRequestMergeStatusUpdated' do
        let(:action) { execute }
      end

      it 'does not process auto-merge' do
        expect(AutoMergeProcessWorker).not_to receive(:perform_async)

        execute
      end

      context 'when auto-merge is enabled' do
        before do
          merge_request.update!(auto_merge_enabled: true, merge_user: author)
        end

        it 'processes the auto-merge' do
          expect(AutoMergeProcessWorker).to receive(:perform_async).with({ 'merge_request_id' => merge_request.id })

          execute
        end
      end

      context 'when the bypass reason exceeds the column limit' do
        before do
          allow(security_policy).to receive(:name).and_return('a' * 1024)
        end

        it 'records a truncated reason', :aggregate_failures do
          expect { execute }.to change { Security::ApprovalPolicyMergeRequestBypassEvent.count }.by(1)

          reason = Security::ApprovalPolicyMergeRequestBypassEvent.last.reason
          expect(reason.length).to eq(1024)
          expect(reason).to start_with('Automatically bypassed by service account')
        end
      end
    end

    context 'when the author is a project bot with an access token listed in bypass_settings' do
      let(:author) { bot_user }

      it 'records a bypass event' do
        expect { execute }.to change { Security::ApprovalPolicyMergeRequestBypassEvent.count }.by(1)

        expect(Security::ApprovalPolicyMergeRequestBypassEvent.last.reason).to eq(
          format(
            s_('SecurityOrchestration|Automatically bypassed by access token %{username} in ' \
              '%{project} according to security policy %{policy}'),
            username: bot_user.username, project: project.full_path, policy: security_policy.name
          )
        )
      end

      it 'audits the bypass as an access token bypass' do
        expect(Gitlab::Audit::Auditor).to receive(:audit).with(
          hash_including(
            name: 'security_policy_merge_request_automatic_bypass',
            message: match(/automatically bypassed by access token #{bot_user.name}/),
            additional_details: hash_including(bypass_type: :access_token, access_token_ids: [token.id])
          )
        )

        execute
      end
    end

    context 'with several policies' do
      let!(:other_policy) { create_policy_with_rule(bypass_settings, policy_index: 1) }
      let!(:not_given_policy) { create_policy_with_rule(bypass_settings, policy_index: 2) }

      let(:security_policies) { [security_policy, other_policy] }

      it 'bypasses only the given policies', :aggregate_failures do
        expect(execute.payload[:security_policies]).to contain_exactly(security_policy, other_policy)
        expect(Security::ApprovalPolicyMergeRequestBypassEvent.pluck(:security_policy_id))
          .to contain_exactly(security_policy.id, other_policy.id)
      end

      it 'audits each bypassed policy once' do
        [security_policy, other_policy].each do |policy|
          expect(Gitlab::Audit::Auditor).to receive(:audit).with(hash_including(target: policy)).once
        end

        execute
      end

      context 'when a bypass for one policy fails the uniqueness validation' do
        before do
          # As if the event was recorded concurrently, after the caller chose the policies.
          create(:approval_policy_merge_request_bypass_event,
            security_policy: other_policy, project: project, merge_request: merge_request, user: human)
        end

        it 'still bypasses the other policies', :aggregate_failures do
          expect { execute }.to change { Security::ApprovalPolicyMergeRequestBypassEvent.count }.by(1)

          expect(execute).to be_success
          expect(execute.payload[:security_policies]).to contain_exactly(security_policy)
        end

        it 'audits only the recorded bypass' do
          expect(Gitlab::Audit::Auditor).to receive(:audit).with(hash_including(target: security_policy)).once
          expect(Gitlab::Audit::Auditor).not_to receive(:audit).with(hash_including(target: other_policy))

          execute
        end
      end
    end

    context 'when the policy is automatically bypassed for an older diff' do
      let!(:bypass_event) do
        create(:approval_policy_merge_request_bypass_event, security_policy: security_policy, project: project,
          merge_request: merge_request, user: author, merge_request_diff: merge_request.merge_request_diff)
      end

      let!(:latest_diff) { create(:merge_request_diff, merge_request: merge_request) }

      let(:security_policies) { [] }
      let(:policies_to_move) { [security_policy] }

      before do
        merge_request.reload
      end

      it 'moves the bypass to the latest diff without an audit event', :aggregate_failures do
        expect(Gitlab::Audit::Auditor).not_to receive(:audit)

        expect { execute }.not_to change { Security::ApprovalPolicyMergeRequestBypassEvent.count }

        expect(execute).to be_success
        expect(execute.payload).to include(security_policies: [], refreshed_security_policies: [security_policy])
        expect(bypass_event.reload.merge_request_diff_id).to eq(latest_diff.id)
      end

      it_behaves_like 'triggers GraphQL subscription mergeRequestMergeStatusUpdated' do
        let(:action) { execute }
      end

      context 'when the bypass was reverted and bypassed manually concurrently' do
        let!(:manual_event) do
          bypass_event.destroy!
          create(:approval_policy_merge_request_bypass_event,
            security_policy: security_policy, project: project, merge_request: merge_request, user: human)
        end

        it 'keeps the manual bypass' do
          expect { execute }.not_to change { manual_event.reload.merge_request_diff_id }.from(nil)
        end

        it_behaves_like 'does not bypass', :no_bypassable_policies
      end

      context 'when the bypass was reverted concurrently' do
        before do
          bypass_event.destroy!
        end

        it_behaves_like 'does not bypass', :no_bypassable_policies
      end

      context 'when the bypass was moved to the latest diff concurrently' do
        before do
          bypass_event.update!(merge_request_diff: latest_diff)
        end

        it_behaves_like 'does not bypass', :no_bypassable_policies
      end

      context 'with another policy whose bypass was reverted concurrently' do
        let!(:other_policy) { create_policy_with_rule(bypass_settings, policy_index: 1) }

        let(:policies_to_move) { [security_policy, other_policy] }

        it 'reports only the moved bypass', :aggregate_failures do
          expect(execute).to be_success
          expect(execute.payload).to include(security_policies: [], refreshed_security_policies: [security_policy])
          expect(bypass_event.reload.merge_request_diff_id).to eq(latest_diff.id)
        end
      end

      context 'when the policy is also bypassed automatically on another merge request' do
        let(:other_merge_request) { create(:merge_request, source_project: project, source_branch: 'improve/awesome') }

        let!(:other_merge_request_event) do
          create(:approval_policy_merge_request_bypass_event, security_policy: security_policy, project: project,
            merge_request: other_merge_request, merge_request_diff: other_merge_request.merge_request_diff,
            user: author)
        end

        it 'moves only the bypass of this merge request' do
          expect { execute }.not_to change { other_merge_request_event.reload.merge_request_diff_id }
        end
      end

      context 'with another policy that is not bypassed yet' do
        let!(:other_policy) { create_policy_with_rule(bypass_settings, policy_index: 1) }

        let(:security_policies) { [other_policy] }

        it 'moves one bypass and records the other', :aggregate_failures do
          expect(Gitlab::Audit::Auditor).to receive(:audit).with(hash_including(target: other_policy)).once

          expect(execute.payload).to include(
            security_policies: [other_policy], refreshed_security_policies: [security_policy]
          )
          expect(Security::ApprovalPolicyMergeRequestBypassEvent.pluck(:merge_request_diff_id))
            .to all(eq(latest_diff.id))
        end
      end
    end

    context 'when the policy is automatically bypassed for the latest diff' do
      let!(:bypass_event) do
        create(:approval_policy_merge_request_bypass_event, security_policy: security_policy, project: project,
          merge_request: merge_request, user: author, merge_request_diff: merge_request.merge_request_diff)
      end

      before do
        # MergeRequestDiff sets latest_merge_request_diff_id with an update after commit.
        merge_request.reload
      end

      it_behaves_like 'does not bypass', :no_bypassable_policies
    end

    context 'when the policy is bypassed manually' do
      before do
        create(:approval_policy_merge_request_bypass_event,
          security_policy: security_policy, project: project, merge_request: merge_request, user: human)
      end

      it_behaves_like 'does not bypass', :no_bypassable_policies
    end

    context 'without policies' do
      let(:security_policies) { [] }

      it_behaves_like 'does not bypass', :no_bypassable_policies
    end

    context 'when the bypass event violates the unique index' do
      before do
        allow(security_policy).to receive(:create_merge_request_bypass_event!).and_raise(ActiveRecord::RecordNotUnique)
      end

      it_behaves_like 'does not bypass', :no_bypassable_policies
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(merge_request_approval_policy_auto_bypass: false)
      end

      it_behaves_like 'does not bypass', :not_available
    end

    context 'when the license is not available' do
      before do
        stub_licensed_features(security_orchestration_policies: false)
      end

      it_behaves_like 'does not bypass', :not_available
    end

    context 'when the merge request comes from a fork' do
      let_it_be(:forked_project) { fork_project(project, nil, repository: true) }

      let(:merge_request) do
        create(:merge_request, source_project: forked_project, target_project: project, author: author)
      end

      context 'when the feature flag is enabled for the target project only' do
        before do
          stub_feature_flags(merge_request_approval_policy_auto_bypass: project)
        end

        it 'bypasses the policy' do
          expect { execute }.to change { Security::ApprovalPolicyMergeRequestBypassEvent.count }.by(1)

          expect(execute).to be_success
        end
      end

      context 'when the feature flag is enabled for the source project only' do
        before do
          stub_feature_flags(merge_request_approval_policy_auto_bypass: forked_project)
        end

        it_behaves_like 'does not bypass', :not_available
      end
    end
  end
end
