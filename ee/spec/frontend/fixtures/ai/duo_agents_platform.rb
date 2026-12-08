# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Duo Agents Platform (GraphQL fixtures)', type: :request, feature_category: :duo_agent_platform do
  include ApiHelpers
  include GraphqlHelpers
  include JavaScriptFixturesHelpers

  base_output_path = 'graphql/ai/duo_agents_platform/'

  let_it_be(:group, freeze: false) { create(:group) }
  let_it_be(:project, freeze: false) { create(:project, :repository, group: group) }
  let_it_be(:user, freeze: false) { create(:user, developer_of: project) }

  before do
    stub_licensed_features(ai_workflows: true)
    stub_saas_features(gitlab_com_subscriptions: false)
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(any_args).and_return(true)
    # rubocop:disable RSpec/AnyInstanceOf -- current_user identity differs across the request
    allow_any_instance_of(User).to receive_messages(allowed_to_use?: true)
    allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
      allow(authorizer).to receive(:allowed_to_use_for_resource?).and_return(true)
    end
    # rubocop:enable RSpec/AnyInstanceOf
  end

  describe GraphQL::Query, 'get_agent_flow_linked_items' do
    let_it_be(:workflow, freeze: false) { create(:duo_workflows_workflow, project: project, user: user) }
    let_it_be(:linked_workflow, freeze: false) do
      create(:duo_workflows_workflow, project: project, user: user, title: 'Fix failing pipeline')
    end

    let_it_be(:source_work_item, freeze: false) do
      create(:work_item, :issue, project: project, title: 'Add README to project root')
    end

    let_it_be(:created_work_item, freeze: false) do
      create(:work_item, :task, project: project, title: 'Follow-up task')
    end

    let_it_be(:created_merge_request, freeze: false) do
      create(:merge_request, source_project: project, title: 'Add README')
    end

    let_it_be(:created_note, freeze: false) do
      create(:note_on_merge_request, project: project, noteable: created_merge_request, author: user)
    end

    let_it_be(:source_pipeline, freeze: false) do
      create(:ci_pipeline, project: project, name: 'Build pipeline')
    end

    let_it_be(:triggered_workflow, freeze: false) do
      create(:duo_workflows_workflow, project: project, user: user)
    end

    let_it_be(:triggered_note, freeze: false) do
      create(:note_on_work_item, project: project, noteable: source_work_item, author: user)
    end

    before_all do
      create(:duo_workflows_workflow_work_item, workflow: workflow, work_item: source_work_item, link_type: :source)
      create(:duo_workflows_workflow_work_item, workflow: workflow, work_item: created_work_item, link_type: :created)
      create(
        :duo_workflows_workflow_merge_request,
        workflow: workflow,
        merge_request: created_merge_request,
        link_type: :created
      )
      create(:duo_workflows_workflow_note, workflow: workflow, note: created_note, link_type: :created)
      create(:duo_workflows_workflow_pipeline, workflow: workflow, pipeline: source_pipeline, link_type: :source)
      create(:duo_workflows_workflow_workflow, workflow: workflow, linked_workflow: linked_workflow, link_type: :source)

      create(:duo_workflows_workflow_note, workflow: triggered_workflow, note: triggered_note, link_type: :triggered)
    end

    it "#{base_output_path}get_agent_flow_linked_items.query.graphql.json" do
      query = get_graphql_query_as_string(
        'ai/duo_agents_platform/graphql/queries/get_agent_flow_linked_items.query.graphql',
        ee: true
      )
      post_graphql(query, current_user: user, variables: { workflowId: workflow.to_global_id.to_s })

      expect_graphql_errors_to_be_empty

      node = graphql_data_at(:duo_workflow_workflows, :edges, 0, :node)
      expect(node).to be_present
      expect(node.dig('workItemLinks', 'nodes')).to contain_exactly(
        a_hash_including('linkType' => 'SOURCE', 'workItem' => a_hash_including('id' => source_work_item.to_gid.to_s)),
        a_hash_including('linkType' => 'CREATED', 'workItem' => a_hash_including('id' => created_work_item.to_gid.to_s))
      )
      expect(node.dig('mergeRequestLinks', 'nodes')).to contain_exactly(
        a_hash_including(
          'linkType' => 'CREATED',
          'mergeRequest' => a_hash_including('id' => created_merge_request.to_gid.to_s)
        )
      )
      expect(node.dig('noteLinks', 'nodes')).to contain_exactly(
        a_hash_including('linkType' => 'CREATED', 'note' => a_hash_including('id' => created_note.to_gid.to_s))
      )
      expect(node.dig('pipelineLinks', 'nodes')).to contain_exactly(
        a_hash_including('linkType' => 'SOURCE', 'pipeline' => a_hash_including('id' => source_pipeline.to_gid.to_s))
      )
      expect(node.dig('workflowLinks', 'nodes')).to contain_exactly(
        a_hash_including(
          'linkType' => 'SOURCE',
          'linkedWorkflow' => a_hash_including('id' => linked_workflow.to_gid.to_s)
        )
      )
    end

    it "#{base_output_path}get_agent_flow_linked_items_triggered_note.query.graphql.json" do
      query = get_graphql_query_as_string(
        'ai/duo_agents_platform/graphql/queries/get_agent_flow_linked_items.query.graphql',
        ee: true
      )
      post_graphql(query, current_user: user, variables: { workflowId: triggered_workflow.to_global_id.to_s })

      expect_graphql_errors_to_be_empty

      node = graphql_data_at(:duo_workflow_workflows, :edges, 0, :node)
      expect(node.dig('noteLinks', 'nodes')).to contain_exactly(
        a_hash_including('linkType' => 'TRIGGERED', 'note' => a_hash_including('id' => triggered_note.to_gid.to_s))
      )
    end
  end
end
