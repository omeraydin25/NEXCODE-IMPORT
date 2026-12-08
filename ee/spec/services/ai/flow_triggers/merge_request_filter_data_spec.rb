# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowTriggers::MergeRequestFilterData, feature_category: :dap_triggers do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:project) { create(:project) }
  let_it_be(:human_merge_request) { create(:merge_request, source_project: project, source_branch: 'human') }
  let_it_be(:flow_draft_merge_request) do
    create(:merge_request, :draft_merge_request, source_project: project, source_branch: 'flow-draft')
  end

  before_all do
    create(:duo_workflows_workflow_merge_request,
      workflow: create(:duo_workflows_workflow, project: project),
      merge_request: flow_draft_merge_request, project: project, link_type: :created)
    # A source link is not a creator.
    create(:duo_workflows_workflow_merge_request,
      workflow: create(:duo_workflows_workflow, project: project),
      merge_request: human_merge_request, project: project, link_type: :source)
  end

  describe '.for' do
    where(:merge_request, :created_by_flow, :draft) do
      ref(:human_merge_request)      | false | false
      ref(:flow_draft_merge_request) | true  | true
    end

    with_them do
      it 'gives a value for each field of Ai::FlowTrigger::MERGE_REQUEST_FILTER_FIELDS', :aggregate_failures do
        data = described_class.for(merge_request)

        expect(data.keys).to match_array(Ai::FlowTrigger::MERGE_REQUEST_FILTER_FIELDS.keys)
        expect(data).to eq(
          'created_by_flow' => created_by_flow, 'draft' => draft, 'closes_blocking_work_item' => false
        )
      end
    end

    describe 'closes_blocking_work_item' do
      let_it_be(:blocker) { create(:issue, project: project) }
      let_it_be(:closed_blocker) { create(:issue, :closed, project: project) }
      let_it_be(:waiting_item) { create(:issue, project: project) }
      let_it_be(:done_item) { create(:issue, :closed, project: project) }

      subject(:closes_blocking_work_item) { described_class.for(human_merge_request)['closes_blocking_work_item'] }

      def link_to_merge_request(issue, link_type: :closes)
        create(:merge_request_issue, merge_request: human_merge_request, issue: issue, link_type: link_type)
      end

      def blocks(source, target)
        create(:issue_link, source: source, target: target, link_type: :blocks)
      end

      it 'is false when the merge request closes no work item' do
        blocks(blocker, waiting_item)

        expect(closes_blocking_work_item).to be(false)
      end

      it 'is true when a closing work item blocks an open work item' do
        link_to_merge_request(blocker)
        blocks(blocker, waiting_item)

        expect(closes_blocking_work_item).to be(true)
      end

      # MergeRequests::CloseIssueWorker can close the work item before the trigger worker runs.
      it 'is true when a closed closing work item blocks an open work item' do
        link_to_merge_request(closed_blocker)
        blocks(closed_blocker, waiting_item)

        expect(closes_blocking_work_item).to be(true)
      end

      it 'is true when one of the closing work items blocks an open work item' do
        link_to_merge_request(blocker)
        link_to_merge_request(closed_blocker)
        blocks(closed_blocker, waiting_item)

        expect(closes_blocking_work_item).to be(true)
      end

      # The merge unblocks nothing: the blocked work item closes with it.
      it 'is false when the merge request also closes the blocked work item' do
        link_to_merge_request(blocker)
        link_to_merge_request(waiting_item)
        blocks(blocker, waiting_item)

        expect(closes_blocking_work_item).to be(false)
      end

      it 'is false when a closing work item blocks only closed work items' do
        link_to_merge_request(blocker)
        blocks(blocker, done_item)

        expect(closes_blocking_work_item).to be(false)
      end

      it 'is false when an open work item blocks the closing work item' do
        link_to_merge_request(blocker)
        blocks(waiting_item, blocker)

        expect(closes_blocking_work_item).to be(false)
      end

      it 'is false when a closing work item only relates to an open work item' do
        link_to_merge_request(blocker)
        create(:issue_link, source: blocker, target: waiting_item, link_type: :relates_to)

        expect(closes_blocking_work_item).to be(false)
      end

      it 'is false when the merge request only mentions a work item that blocks an open work item' do
        link_to_merge_request(blocker, link_type: :mentioned)
        blocks(blocker, waiting_item)

        expect(closes_blocking_work_item).to be(false)
      end
    end
  end
end
