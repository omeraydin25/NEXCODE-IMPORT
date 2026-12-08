# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowTriggers::FixLoop::PipelineFixRunCheck, feature_category: :dap_triggers do
  let_it_be(:project) { create(:project, :repository, :in_group) }
  let_it_be(:bot) { create(:user, :duo_code_review_bot, username: 'GitLabDuo') }
  let_it_be(:human) { create(:user) }
  let_it_be_with_reload(:merge_request) { create(:merge_request, source_project: project, target_project: project) }
  let_it_be(:developer_item) do
    create(:ai_catalog_item, :flow, :public, foundational_flow_reference: 'developer/v1')
  end

  let_it_be(:trigger) do
    create(:ai_flow_trigger, :for_catalog_consumer,
      project: project,
      ai_catalog_item_consumer: create(:ai_catalog_item_consumer, :child_item_consumer,
        project: project, item: developer_item),
      event_types: [Ai::FlowTrigger::EVENT_TYPES[:merge_request]]
    )
  end

  let_it_be_with_reload(:pipeline) do
    create(:ci_pipeline, :failed, project: project, ref: merge_request.source_branch,
      sha: merge_request.diff_head_sha)
  end

  let(:reviewer) { bot }
  let(:content) { nil }
  let!(:review_session) { travel_to(1.minute.ago) { create_session(Ai::Catalog::FoundationalFlow.code_review_v1) } }

  subject(:result) { described_class.new(merge_request, pipeline: pipeline, reviewer: reviewer).execute }

  before_all do
    merge_request.update!(head_pipeline: pipeline)
    create(:duo_workflows_workflow_merge_request, merge_request: merge_request, project: project, link_type: :created,
      workflow: create(:duo_workflows_workflow, project: project))
  end

  before do
    # The last push comes before the approval.
    merge_request.merge_request_diff.update!(created_at: 5.minutes.ago)
    create(:approval, merge_request: merge_request, user: reviewer)
    allow(Ai::FlowTriggers::FixLoop::Config).to receive(:for_project).with(project)
      .and_return(Ai::FlowTriggers::FixLoop::Config.new(content))
  end

  def create_session(flow, **attributes)
    create(:duo_workflows_workflow, :finished, project: project, merge_request: merge_request,
      workflow_definition: flow.foundational_flow_reference, **attributes)
  end

  def create_fix_run(at)
    travel_to(at) do
      create_session(Ai::Catalog::FoundationalFlow.developer_v1,
        trigger_event_type: :merge_request, trigger_flow_trigger: trigger)
    end
  end

  # A push before the head diff. It keeps the head commit, so the head pipeline does not change.
  def create_push(at)
    create(:merge_request_diff, merge_request: merge_request, importing: true,
      head_commit_sha: merge_request.diff_head_sha, created_at: at)
  end

  shared_examples 'starts no fix run' do |reason|
    it "starts no fix run because of #{reason}", :aggregate_failures do
      expect(result).to be_error
      expect(result.reason).to eq(reason)
    end
  end

  it 'starts a fix run as a child of the review session that approved' do
    expect(result.payload).to eq(trigger: trigger, parent_workflow: review_session, reviewer: bot)
  end

  context 'without the user of an approval event' do
    subject(:result) { described_class.new(merge_request, pipeline: pipeline).execute }

    it 'takes the reviewer from the approval' do
      expect(result.payload).to eq(trigger: trigger, parent_workflow: review_session, reviewer: bot)
    end

    context 'when only another user approves' do
      let(:reviewer) { human }

      it_behaves_like 'starts no fix run', :not_approved
    end

    context 'when the reviewer of the configuration is a human' do
      let(:content) { "review:\n  reviewer: #{human.username}\n" }
      let(:reviewer) { human }

      it 'takes the human reviewer from the approval' do
        expect(result.payload).to eq(trigger: trigger, parent_workflow: nil, reviewer: human)
      end
    end
  end

  context 'with a later review session that started after the approval' do
    before do
      travel_to(1.minute.from_now) { create_session(Ai::Catalog::FoundationalFlow.code_review_v1) }
    end

    it 'uses the review session before the approval' do
      expect(result.payload[:parent_workflow]).to eq(review_session)
    end
  end

  context 'when the reviewer of the configuration is a human' do
    let(:content) { "review:\n  reviewer: #{human.username}\n" }
    let(:reviewer) { human }

    it 'starts a fix run without a parent session' do
      expect(result.payload).to eq(trigger: trigger, parent_workflow: nil, reviewer: human)
    end

    context 'when flows cannot start other flows' do
      before do
        stub_feature_flags(ai_flow_trigger_chaining: false)
      end

      it 'still starts a fix run' do
        expect(result).to be_success
      end
    end
  end

  context 'when the reviewer of the configuration is another account' do
    let_it_be(:service_account) { create(:service_account) }

    let(:content) { "review:\n  reviewer: #{service_account.username}\n" }
    let(:reviewer) { service_account }

    it_behaves_like 'starts no fix run', :no_flow_trigger

    it 'says that the reviewer is not a human' do
      expect(result.message).to eq('Reviewer is not a human.')
    end
  end

  context 'when the merge request is a draft' do
    before do
      merge_request.update!(title: "Draft: #{merge_request.title}")
    end

    it_behaves_like 'starts no fix run', :draft

    # The draft gate comes before the configuration gate, as in every fix loop check.
    context 'when the configuration is not valid' do
      let(:content) { "review:\n  max_rounds: 3\n" }

      it_behaves_like 'starts no fix run', :draft
    end
  end

  context 'when another user approved' do
    let(:reviewer) { human }

    it_behaves_like 'starts no fix run', :other_reviewer
  end

  context 'when the configuration is not valid' do
    let(:content) { "review:\n  max_rounds: 3\n" }

    it_behaves_like 'starts no fix run', :invalid_config
  end

  context 'when the pipeline did not fail' do
    before do
      pipeline.update!(status: :running)
    end

    it_behaves_like 'starts no fix run', :not_failed_head_pipeline
  end

  context 'when the pipeline is not the head pipeline' do
    before do
      merge_request.update!(head_pipeline: create(:ci_pipeline, :failed, project: project,
        ref: merge_request.source_branch, sha: merge_request.diff_head_sha))
    end

    it_behaves_like 'starts no fix run', :not_failed_head_pipeline
  end

  context 'when the reviewer no longer approves' do
    before do
      merge_request.approvals.delete_all
    end

    it_behaves_like 'starts no fix run', :not_approved
  end

  context 'when the approval is for an earlier push' do
    before do
      merge_request.merge_request_diff.update!(created_at: 1.minute.from_now)
    end

    it_behaves_like 'starts no fix run', :not_approved
  end

  context 'when a fix run started after the approval' do
    before do
      create_fix_run(1.minute.from_now)
    end

    it_behaves_like 'starts no fix run', :fix_run_after_approval
  end

  context 'when a fix run started after the last push and before the approval' do
    before do
      create_fix_run(1.minute.ago)
    end

    it_behaves_like 'starts no fix run', :fix_run_before_approval
  end

  context 'when no flow trigger runs on a failed pipeline' do
    before do
      Ai::FlowTrigger.find(trigger.id).update!(filter: { 'merge_request' => { 'rules' => [
        { 'field' => 'action', 'operator' => 'in', 'value' => ['requested_changes'] }
      ] } })
    end

    it_behaves_like 'starts no fix run', :no_flow_trigger
  end

  context 'when flows cannot start other flows' do
    before do
      stub_feature_flags(ai_flow_trigger_chaining: false)
    end

    it_behaves_like 'starts no fix run', :no_flow_trigger

    it 'says that flows cannot start other flows' do
      expect(result.message).to eq('Flows cannot start other flows.')
    end
  end

  context 'without a review session before the approval' do
    let!(:review_session) { nil }

    it_behaves_like 'starts no fix run', :no_review_session
  end

  describe 'the count of fix runs' do
    let(:content) { "review:\n  max_fix_runs: 2\n" }

    before do
      travel_to(30.minutes.ago) { SystemNoteService.approve_mr(merge_request, reviewer) }
      create_fix_run(20.minutes.ago)
      create_fix_run(10.minutes.ago)
    end

    it 'reaches max_fix_runs with the fix runs since the first approval', :aggregate_failures do
      expect(result).to be_error
      expect(result.reason).to eq(:max_fix_runs)
      expect(result.payload).to include(trigger: trigger, reviewer: bot)
      expect(result.payload[:config].max_fix_runs).to eq(2)
    end

    context 'with a later approval of the reviewer' do
      before do
        travel_to(15.minutes.ago) { SystemNoteService.approve_mr(merge_request, reviewer) }
      end

      it_behaves_like 'starts no fix run', :max_fix_runs
    end

    context 'when a human marked the merge request as ready after the first approval' do
      before do
        travel_to(15.minutes.ago) { SystemNoteService.handle_merge_request_draft(merge_request, project, human) }
      end

      it 'counts from the next approval' do
        expect(result).to be_success
      end
    end

    context 'when a flow marked the merge request as ready' do
      before do
        travel_to(15.minutes.ago) { SystemNoteService.handle_merge_request_draft(merge_request, project, bot) }
      end

      it_behaves_like 'starts no fix run', :max_fix_runs
    end

    context 'with a fix run before the push before the first approval' do
      let(:content) { "review:\n  max_fix_runs: 3\n" }

      before do
        create_fix_run(40.minutes.ago)
        create_push(35.minutes.ago)
      end

      it 'does not count it' do
        expect(result).to be_success
      end
    end

    context 'with a fix run between the push before the first approval and its note' do
      let(:content) { "review:\n  max_fix_runs: 3\n" }

      before do
        create_push(35.minutes.ago)
        create_fix_run(32.minutes.ago)
      end

      it_behaves_like 'starts no fix run', :max_fix_runs
    end

    context 'with a higher limit' do
      let(:content) { "review:\n  max_fix_runs: 3\n" }

      it 'starts a fix run' do
        expect(result).to be_success
      end
    end
  end

  # CreateApprovalNoteWorker adds the note of an approval in its own job, so the note can come after the fix run that
  # the approval started. The next review removes the approval of the bot, so only the note stays.
  context 'when the note of the first approval comes after the fix run that the approval started' do
    let(:content) { "review:\n  max_fix_runs: 1\n" }

    before do
      create_push(25.minutes.ago)
      create_fix_run(40.minutes.ago)
      create_fix_run(20.minutes.ago)
      travel_to(18.minutes.ago) { SystemNoteService.approve_mr(merge_request, reviewer) }
    end

    it_behaves_like 'starts no fix run', :max_fix_runs

    context 'with a limit above the fix runs since that push' do
      let(:content) { "review:\n  max_fix_runs: 2\n" }

      it 'does not count the fix run before that push' do
        expect(result).to be_success
      end
    end
  end
end
