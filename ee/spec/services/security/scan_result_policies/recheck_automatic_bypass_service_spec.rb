# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::RecheckAutomaticBypassService, feature_category: :security_policy_management do
  let_it_be(:project) { create(:project, :repository) }
  let_it_be(:service_account) { create(:user, :service_account) }
  let_it_be(:bot_user) { create(:user, :project_bot) }
  let_it_be(:token) { create(:personal_access_token, user: bot_user) }
  let_it_be(:human) { create(:user) }

  let(:author) { service_account }
  let(:commit_signers) { [author, author] }
  let(:commits) do
    commit_signers.map do |signer|
      signature = instance_double(CommitSignatures::GpgSignature,
        verified_committer?: signer.present?, verified?: true, signed_by_user: signer)

      instance_double(Commit, signature: signature)
    end
  end

  let(:bypass_settings) { { service_accounts: [{ id: service_account.id }], access_tokens: [{ id: token.id }] } }

  let(:merge_request) { create(:merge_request, source_project: project, author: author) }
  let(:security_policy) { create_policy_with_rule(bypass_settings) }

  subject(:execute) { described_class.new(merge_request: merge_request).execute }

  before do
    stub_licensed_features(security_orchestration_policies: true)
    # MergeRequestDiff sets latest_merge_request_diff_id with an update after commit.
    merge_request.reload
    allow(merge_request).to receive(:commits).with(load_from_gitaly: true).and_return(commits)
    security_policy
  end

  def create_policy_with_rule(settings, policy_index: 0)
    policy = create(:security_policy, linked_projects: [project], policy_index: policy_index,
      content: { bypass_settings: settings })
    policy_rule = create(:approval_policy_rule, security_policy: policy)
    create(:approval_merge_request_rule, merge_request: merge_request, approval_policy_rule: policy_rule)
    policy
  end

  def create_automatic_bypass(policy, merge_request_diff: merge_request.merge_request_diff)
    create(:approval_policy_merge_request_bypass_event, security_policy: policy, project: project,
      merge_request: merge_request, user: author, merge_request_diff: merge_request_diff)
  end

  def bypassed_policy_ids
    Security::ApprovalPolicyMergeRequestBypassEvent.where(merge_request: merge_request).pluck(:security_policy_id)
  end

  shared_examples 'does not change any bypass' do
    it 'does not record, move or revert a bypass', :aggregate_failures do
      expect(Security::ScanResultPolicies::AutomaticBypassMergeRequestService).not_to receive(:new)
      expect(Security::ScanResultPolicies::RevertAutomaticBypassMergeRequestService).not_to receive(:new)

      execute
    end
  end

  shared_examples 'does not load commits from Gitaly' do
    it 'does not load commits from Gitaly' do
      expect(merge_request).not_to receive(:commits)

      execute
    end
  end

  shared_examples 'reverts the bypass' do
    it 'deletes the bypass event and audits the revert as the author', :aggregate_failures do
      expect(Gitlab::Audit::Auditor).to receive(:audit).with(hash_including(
        name: 'security_policy_merge_request_automatic_bypass_reverted', author: author
      ))

      expect(execute).to be_success
      expect(Security::ApprovalPolicyMergeRequestBypassEvent.exists?(bypass_event.id)).to be(false)
    end
  end

  describe '#execute' do
    context 'when the bot author is listed in bypass_settings and signed every commit' do
      it 'bypasses the policy for the latest diff', :aggregate_failures do
        expect(Security::ScanResultPolicies::AutomaticBypassMergeRequestService).to receive(:new).with(
          merge_request: merge_request, current_user: author, security_policies: [security_policy],
          policies_to_move: []
        ).and_call_original

        expect(execute).to be_success
        expect(Security::ApprovalPolicyMergeRequestBypassEvent.last).to have_attributes(
          security_policy: security_policy, user: author, merge_request_diff: merge_request.merge_request_diff
        )
      end

      context 'when the author is a project bot with a listed access token' do
        let(:author) { bot_user }

        it 'bypasses the policy' do
          execute

          expect(bypassed_policy_ids).to contain_exactly(security_policy.id)
        end
      end
    end

    context 'when a commit is not signed by the author' do
      let(:commit_signers) { [author, human] }

      it_behaves_like 'does not change any bypass'
    end

    context 'when the policy is automatically bypassed for the latest diff' do
      before do
        create_automatic_bypass(security_policy)
      end

      it_behaves_like 'does not change any bypass'
      it_behaves_like 'does not load commits from Gitaly'
    end

    context 'when the policy is automatically bypassed for an older diff' do
      let!(:bypass_event) { create_automatic_bypass(security_policy) }
      let!(:latest_diff) { create(:merge_request_diff, merge_request: merge_request) }

      before do
        merge_request.reload
        allow(merge_request).to receive(:commits).with(load_from_gitaly: true).and_return(commits)
      end

      it 'moves the bypass to the latest diff without an audit event', :aggregate_failures do
        expect(Gitlab::Audit::Auditor).not_to receive(:audit)

        expect(execute).to be_success
        expect(bypass_event.reload.merge_request_diff_id).to eq(latest_diff.id)
      end

      context 'with another policy that is not bypassed yet' do
        let!(:other_policy) { create_policy_with_rule(bypass_settings, policy_index: 1) }

        it 'moves one bypass and records the other' do
          expect(Security::ScanResultPolicies::AutomaticBypassMergeRequestService).to receive(:new).with(
            merge_request: merge_request, current_user: author, security_policies: [other_policy],
            policies_to_move: [security_policy]
          ).and_call_original

          execute

          expect(Security::ApprovalPolicyMergeRequestBypassEvent.where(merge_request: merge_request)
            .pluck(:merge_request_diff_id)).to all(eq(latest_diff.id))
        end
      end

      context 'when a commit is signed by another user' do
        let(:commit_signers) { [author, human] }

        it_behaves_like 'reverts the bypass'
      end

      context 'when a commit is not signed' do
        let(:commit_signers) { [author, nil] }

        it_behaves_like 'reverts the bypass'
      end
    end

    context 'when the policy no longer lists the bot' do
      let(:bypass_settings) { { users: [{ id: human.id }] } }
      let!(:bypass_event) { create_automatic_bypass(security_policy) }

      it_behaves_like 'reverts the bypass'
      it_behaves_like 'does not load commits from Gitaly'
    end

    context 'with several automatically bypassed policies' do
      let!(:policy_without_bot) { create_policy_with_rule({ users: [{ id: human.id }] }, policy_index: 1) }
      let!(:kept_event) { create_automatic_bypass(security_policy) }
      let!(:bypass_event) { create_automatic_bypass(policy_without_bot) }

      it_behaves_like 'reverts the bypass'
      it_behaves_like 'does not load commits from Gitaly'

      it 'keeps the bypass of the policy that still lists the bot' do
        execute

        expect(bypassed_policy_ids).to contain_exactly(security_policy.id)
      end
    end

    context 'when the policy is bypassed manually' do
      before do
        create(:approval_policy_merge_request_bypass_event,
          security_policy: security_policy, project: project, merge_request: merge_request, user: human)
      end

      it_behaves_like 'does not change any bypass'
      it_behaves_like 'does not load commits from Gitaly'
    end

    it 'does not preload the bypass events of the policies' do
      expect(merge_request).to receive(:security_policies_with_bypass_settings)
        .with(preload_bypass_events: false).and_call_original

      execute
    end

    context 'when the author is a human' do
      let(:author) { human }

      it_behaves_like 'does not change any bypass'
      it_behaves_like 'does not load commits from Gitaly'
    end

    context 'when the author is an AI service account' do
      let_it_be(:ai_service_account) { create(:user, :ai_service_account) }

      let(:author) { ai_service_account }
      let(:bypass_settings) { { service_accounts: [{ id: ai_service_account.id }] } }

      it_behaves_like 'does not change any bypass'
      it_behaves_like 'does not load commits from Gitaly'
    end

    context 'when the merge request has no diff' do
      before do
        allow(merge_request).to receive(:merge_request_diff).and_return(nil)
      end

      it_behaves_like 'does not change any bypass'
      it_behaves_like 'does not load commits from Gitaly'
    end

    context 'when the merge request diff is not persisted' do
      before do
        allow(merge_request).to receive(:merge_request_diff).and_return(build(:merge_request_diff))
      end

      it_behaves_like 'does not change any bypass'
      it_behaves_like 'does not load commits from Gitaly'
    end

    context 'when the merge request is closed' do
      before do
        merge_request.close!
      end

      it 'returns an error' do
        expect(execute.reason).to eq(:not_open)
      end

      it_behaves_like 'does not change any bypass'
      it_behaves_like 'does not load commits from Gitaly'
    end

    context 'when automatic bypass is not available' do
      before do
        stub_feature_flags(merge_request_approval_policy_auto_bypass: false)
      end

      it 'returns an error' do
        expect(execute.reason).to eq(:not_available)
      end

      it_behaves_like 'does not change any bypass'
      it_behaves_like 'does not load commits from Gitaly'
    end
  end
end
