# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::Flows::ExecuteMergeRequestPushedWorkflowTriggersWorker, feature_category: :dap_triggers do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :repository) }
  # The merge request existed at an older head before the push.
  let_it_be(:merge_request) do
    create(:merge_request, source_project: project, target_project: project).tap do |mr|
      base_sha = mr.diff_base_sha
      mr.merge_request_diff.update_column(:head_commit_sha, mr.target_branch_sha)
      create(:merge_request_diff, merge_request: mr, base_commit_sha: base_sha, head_commit_sha: mr.source_branch_sha)
    end
  end

  let_it_be(:service_account) { create(:service_account) }
  let_it_be(:pushed_filter) do
    { 'merge_request' => { 'rules' => [{ 'field' => 'action', 'operator' => 'in', 'value' => %w[pushed] }] } }
  end

  let_it_be_with_reload(:flow_trigger) do
    create(:ai_flow_trigger,
      project: project,
      user: service_account,
      event_types: [Ai::FlowTrigger::EVENT_TYPES[:merge_request]],
      filter: pushed_filter
    )
  end

  let(:newrev) { merge_request.source_branch_sha }

  let(:cloud_event) do
    MergeRequests::PushedCloudEvent.build(
      merge_request: merge_request,
      current_user: user,
      oldrev: merge_request.target_branch_sha,
      newrev: newrev
    )
  end

  let(:resource) { merge_request }
  let(:event) { cloud_event }

  let(:wrong_event) do
    MergeRequests::MergedCloudEvent.build(merge_request: merge_request, current_user: user)
  end

  let(:doomed_resource) do
    create(:merge_request, source_project: project, target_project: project, source_branch: 'doomed-branch')
  end

  let(:doomed_resource_event) do
    MergeRequests::PushedCloudEvent.build(
      merge_request: doomed_resource, current_user: user, oldrev: Gitlab::Git::SHA1_BLANK_SHA, newrev: newrev
    )
  end

  it_behaves_like 'subscribes to event'
  it_behaves_like 'a cloud events flow trigger worker' do
    # Ai::MergeRequestFlowTriggerFilterData adds the merge request fields.
    let(:filter_data) do
      { 'action' => 'pushed', 'created_by_flow' => false, 'draft' => false, 'closes_blocking_work_item' => false }
    end
  end

  describe '#handle_event' do
    subject(:handle_event) { described_class.new.handle_event(cloud_event) }

    let(:run_service) { instance_double(Ai::FlowTriggers::RunService, execute: nil) }

    before do
      allow(Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)
    end

    it 'starts a flow for a trigger that selects the pushed action' do
      expect(run_service).to receive(:execute).with({ input: merge_request.iid.to_s, event: :merge_request,
        action: 'pushed' })

      handle_event
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(ai_flow_trigger_merge_request_pushed: false)
      end

      it 'does not start a flow' do
        expect(run_service).not_to receive(:execute)

        handle_event
      end
    end

    context 'when a later push moved the source branch' do
      let(:newrev) { merge_request.target_branch_sha }

      it 'does not start a flow' do
        expect(run_service).not_to receive(:execute)

        handle_event
      end
    end

    context 'when the latest diff is not for the push' do
      before do
        create(:merge_request_diff, merge_request: merge_request,
          base_commit_sha: merge_request.target_branch_sha, head_commit_sha: merge_request.target_branch_sha)
      end

      it 'does not start a flow' do
        expect(run_service).not_to receive(:execute)

        handle_event
      end
    end

    # A second push or a retarget before the refresh runs reloads the diff at the same head.
    context 'when the previous diff already had the head of the push' do
      before do
        create(:merge_request_diff, merge_request: merge_request,
          base_commit_sha: merge_request.diff_base_sha, head_commit_sha: newrev)
      end

      it 'starts a flow' do
        expect(run_service).to receive(:execute)

        handle_event
      end
    end

    context 'when the merge request was created at the head of the push' do
      before do
        merge_request.merge_request_diffs.update_all(head_commit_sha: newrev)
      end

      it 'does not start a flow' do
        expect(run_service).not_to receive(:execute)

        handle_event
      end
    end

    context 'when the merge request is not open' do
      let(:closed_merge_request) do
        create(:merge_request, :closed, source_project: project, target_project: project,
          source_branch: 'feature', target_branch: 'master')
      end

      let(:cloud_event) do
        MergeRequests::PushedCloudEvent.build(
          merge_request: closed_merge_request, current_user: user, oldrev: Gitlab::Git::SHA1_BLANK_SHA,
          newrev: closed_merge_request.source_branch_sha
        )
      end

      it 'does not start a flow' do
        expect(run_service).not_to receive(:execute)

        handle_event
      end
    end

    context 'when a non-human user pushed' do
      let_it_be(:bot) { create(:service_account) }

      let(:cloud_event) do
        MergeRequests::PushedCloudEvent.build(
          merge_request: merge_request, current_user: bot, oldrev: merge_request.target_branch_sha, newrev: newrev
        )
      end

      it 'does not start a flow' do
        expect(run_service).not_to receive(:execute)

        handle_event
      end
    end

    # A git push links the human for permission checks only, like /internal/post_receive does.
    context 'when a flow acting with a composite identity pushed', :request_store do
      let_it_be(:flow_service_account) { create(:user, :service_account, composite_identity_enforced: true) }

      let(:cloud_event) do
        MergeRequests::PushedCloudEvent.build(
          merge_request: merge_request, current_user: flow_service_account,
          oldrev: merge_request.target_branch_sha, newrev: newrev
        )
      end

      before do
        ::Gitlab::Auth::Identity.link_from_scoped_user_id(flow_service_account, user.id)
      end

      it 'does not start a flow' do
        expect(cloud_event.data[:gitlab_composite_actor_id]).to be_nil
        expect(run_service).not_to receive(:execute)

        handle_event
      end
    end

    context 'when the feature flag is enabled only for the top-level namespace of the project' do
      before do
        stub_feature_flags(ai_flow_trigger_merge_request_pushed: project.root_ancestor)
      end

      it 'starts a flow' do
        expect(run_service).to receive(:execute)

        handle_event
      end
    end

    context 'when the filter of the trigger does not select the pushed action' do
      using RSpec::Parameterized::TableSyntax

      where(:filter) do
        [
          [{}],
          [{ 'merge_request' => { 'rules' => [{ 'field' => 'draft', 'operator' => 'in', 'value' => [false] }] } }],
          [{ 'merge_request' => { 'rules' => [{ 'field' => 'action', 'operator' => 'in', 'value' => %w[merged] }] } }]
        ]
      end

      with_them do
        before do
          flow_trigger.update_column(:filter, filter)
        end

        it 'does not start a flow' do
          expect(run_service).not_to receive(:execute)

          handle_event
        end
      end
    end
  end
end
