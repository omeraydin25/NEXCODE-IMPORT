# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::LinkClosingWorkItemService, feature_category: :duo_agent_platform do
  let_it_be(:project) { create(:project, :repository) }
  let_it_be(:user) { create(:user, maintainer_of: project) }

  let(:work_item) { create(:work_item, :task, project: project) }
  let(:trigger_event_type) { :work_item }
  let(:workflow_definition) { 'developer/v1' }
  let(:workflow) do
    create(:duo_workflows_workflow, project: project, user: user, workflow_definition: workflow_definition,
      trigger_event_type: trigger_event_type, work_item: work_item)
  end

  let(:description) { 'please fix' }
  # The merge request targets the default branch, so its description can close the work item.
  let(:merge_request) do
    create(:merge_request, source_project: project, source_branch: 'feature', target_branch: 'master',
      author: user, description: description)
  end

  let(:closing_links) do
    merge_request.reload.merge_request_closing_issues.map { |link| [link.issue_id, link.from_mr_description] }
  end

  subject(:execute) do
    described_class.new(workflow: workflow, merge_request: merge_request, current_user: user).execute
  end

  describe '#execute' do
    where(:trigger_event_type) { %i[work_item assign] }

    with_them do
      it 'links the work item as closed by the merge request, outside the description', :aggregate_failures do
        expect(execute).to be_success
        expect(closing_links).to eq([[work_item.id, false]])
      end
    end

    context 'when the session linked only this merge request as created' do
      before do
        create(:duo_workflows_workflow_merge_request, workflow: workflow, merge_request: merge_request,
          link_type: :created)
      end

      it 'links the work item' do
        execute

        expect(closing_links).to eq([[work_item.id, false]])
      end
    end

    context 'when a mention started the session' do
      let(:trigger_event_type) { :mention }

      it 'links nothing, because a mention can ask for only a part of the work', :aggregate_failures do
        expect(execute).to be_success
        expect(closing_links).to be_empty
      end
    end

    context 'when the session has no work item' do
      let(:work_item) { nil }

      it 'links nothing', :aggregate_failures do
        expect(execute).to be_success
        expect(closing_links).to be_empty
      end
    end

    context 'when the flow of the session resolves no closing work item' do
      let(:workflow_definition) { ::Ai::Catalog::FoundationalFlow.fix_pipeline_v1.foundational_flow_reference }

      it 'links nothing, and reads no other merge request of the session', :aggregate_failures do
        expect(::Ai::DuoWorkflows::WorkflowMergeRequest).not_to receive(:created_other_than?)

        expect(execute).to be_success
        expect(closing_links).to be_empty
      end
    end

    context 'when the workflow definition is not a foundational flow' do
      let(:workflow_definition) { 'not_a_real_flow' }

      it 'links nothing', :aggregate_failures do
        expect(execute).to be_success
        expect(closing_links).to be_empty
      end
    end

    context 'when the session created a merge request before' do
      before do
        create(:duo_workflows_workflow_merge_request, workflow: workflow,
          merge_request: create(:merge_request, source_project: project, source_branch: 'feature_conflict'),
          link_type: :created)
      end

      it 'links nothing, because only the first merge request implements the work item', :aggregate_failures do
        expect(execute).to be_success
        expect(closing_links).to be_empty
      end
    end

    context 'when the description has no closing pattern' do
      it 'keeps the link when GitLab rebuilds the links of the description' do
        execute
        merge_request.persist_merge_request_issues!(user)

        expect(closing_links).to eq([[work_item.id, false]])
      end
    end

    context 'when the description closes the work item too' do
      let(:description) { "Closes #{work_item.to_reference}" }

      it 'keeps one link, which the description now holds' do
        execute
        merge_request.persist_merge_request_issues!(user)

        expect(closing_links).to eq([[work_item.id, true]])
      end
    end

    context 'when the user cannot read the work item' do
      let(:work_item) { create(:work_item, :task, project: create(:project, :private)) }

      it 'links nothing, and logs why', :aggregate_failures do
        allow(::Gitlab::AppLogger).to receive(:warn).and_call_original
        expect(::Gitlab::AppLogger).to receive(:warn).with(hash_including(
          'message' => 'Duo workflow merge request does not close its work item',
          'error_message' => _('No work items found that you have permission to link.'),
          'duo_workflow_id' => workflow.id,
          'merge_request_id' => merge_request.id,
          'work_item_id' => work_item.id
        ))

        expect(execute).to be_error
        expect(closing_links).to be_empty
      end
    end

    context 'when the user can read the work item but cannot close it' do
      let(:work_item) { create(:work_item, :task, project: create(:project, :public)) }

      it 'links nothing, and logs why', :aggregate_failures do
        allow(::Gitlab::AppLogger).to receive(:warn).and_call_original
        expect(::Gitlab::AppLogger).to receive(:warn).with(hash_including(
          'message' => 'Duo workflow merge request does not close its work item',
          'error_message' => a_string_including(format(
            _('You are not allowed to close %{work_item_reference} by merging this merge request.'),
            work_item_reference: work_item.to_reference(project)
          )),
          'work_item_id' => work_item.id
        ))

        expect(execute).to be_error
        expect(closing_links).to be_empty
      end
    end
  end
end
