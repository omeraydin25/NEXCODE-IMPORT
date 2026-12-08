# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::Flows::ExecuteMergeRequestCreatedWorkflowTriggersWorker,
  feature_category: :dap_triggers do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project) }
  let_it_be(:merge_request) do
    create(:merge_request, :skip_diff_creation, source_project: project, target_project: project)
  end

  let_it_be(:service_account) { create(:service_account) }
  let_it_be(:flow_trigger) do
    create(:ai_flow_trigger,
      project: project,
      user: service_account,
      event_types: [Ai::FlowTrigger::EVENT_TYPES[:merge_request]]
    )
  end

  let(:cloud_event) do
    MergeRequests::AfterCreateCloudEvent.build(
      merge_request: merge_request,
      current_user: user
    )
  end

  let(:resource) { merge_request }
  let(:event) { cloud_event }

  let(:wrong_event) do
    MergeRequests::DraftStateChangeEvent.new(
      data: { current_user_id: user.id, merge_request_id: merge_request.id }
    )
  end

  let(:doomed_resource) do
    create(
      :merge_request, :skip_diff_creation,
      source_project: project, target_project: project, source_branch: 'doomed-branch'
    )
  end

  let(:doomed_resource_event) do
    MergeRequests::AfterCreateCloudEvent.build(
      merge_request: doomed_resource,
      current_user: user
    )
  end

  it_behaves_like 'subscribes to event'
  it_behaves_like 'a cloud events flow trigger worker' do
    # Ai::MergeRequestFlowTriggerFilterData adds the merge request fields.
    let(:filter_data) do
      { 'action' => 'created', 'created_by_flow' => false, 'draft' => false, 'closes_blocking_work_item' => false }
    end
  end

  it_behaves_like 'a merge request flow trigger worker with scope filters' do
    let(:event_for) do
      ->(merge_request) { MergeRequests::AfterCreateCloudEvent.build(merge_request: merge_request, current_user: user) }
    end
  end
end
