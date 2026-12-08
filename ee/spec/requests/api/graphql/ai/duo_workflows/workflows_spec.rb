# frozen_string_literal: true

require 'spec_helper'

# rubocop:disable RSpec/MultipleMemoizedHelpers -- Many cases to deal with here.
RSpec.describe 'Querying Duo Workflows Workflows', feature_category: :duo_agent_platform do
  include Ai::Catalog::TestHelpers
  include GraphqlHelpers

  let_it_be_with_reload(:ai_settings) { create(:namespace_ai_settings, duo_workflow_mcp_enabled: true) }
  let_it_be_with_reload(:group) { create(:group, ai_settings: ai_settings) }
  let_it_be_with_reload(:user) { create(:user, developer_of: group) }
  let_it_be_with_reload(:another_user) { create(:user, developer_of: group) }
  let_it_be_with_reload(:project) { create(:project, :public, group: group, creator: another_user) }
  let_it_be_with_reload(:project_2) { create(:project, :public, group: group, creator: another_user) }
  let_it_be_with_reload(:user_api_token) { create(:personal_access_token, user: user) }
  let_it_be(:workflow_without_environment, freeze: false) do
    create(:duo_workflows_workflow, project: project, user: user, created_at: 1.day.ago).tap do |workflow|
      workload = create(:ci_workload, project: project)
      workflow.workflows_workloads.create!(workload: workload, project: project)
      create(:ci_build, pipeline: workload.pipeline, project: project)
    end
  end

  let_it_be(:ai_catalog_item_version, freeze: false) { create(:ai_catalog_agent_version) }

  let_it_be(:workflow_with_ide_environment, freeze: false) do
    create(:duo_workflows_workflow, environment: :ide, project: project, user: user, created_at: 1.day.ago)
  end

  let_it_be(:workflow_with_web_environment, freeze: false) do
    create(:duo_workflows_workflow, environment: :web, project: project, user: user, created_at: 1.day.ago)
  end

  let_it_be(:remote_execution_workflow_another_user, freeze: false) do
    create(:duo_workflows_workflow, project: project, user: another_user, environment: :web,
      workflow_definition: :convert_to_gitlab_ci)
  end

  let_it_be(:archived_workflow, freeze: false) do
    create(:duo_workflows_workflow,
      project: project,
      user: user,
      created_at: (Ai::DuoWorkflows::CHECKPOINT_RETENTION_DAYS + 1).days.ago)
  end

  let_it_be(:stalled_workflow, freeze: false) do
    workflow = create(:duo_workflows_workflow, project: project, user: user)
    workflow.start!
    workflow
  end

  let_it_be(:non_stalled_workflow_with_checkpoint, freeze: false) do
    workflow = create(:duo_workflows_workflow, project: project, user: user)
    workflow.start!
    create(:duo_workflows_checkpoint, workflow: workflow, project: workflow.project)
    workflow
  end

  let_it_be(:namespace_level_workflow, freeze: false) do
    create(:duo_workflows_workflow, :agentic_chat, namespace: group, user: user)
  end

  let_it_be(:workflows, freeze: false) do
    [
      workflow_without_environment,
      workflow_with_ide_environment,
      workflow_with_web_environment,
      archived_workflow,
      stalled_workflow,
      non_stalled_workflow_with_checkpoint
    ]
  end

  let_it_be(:workflows_project_2, freeze: false) do
    create_list(:duo_workflows_workflow, 2, project: project_2, user: user,
      ai_catalog_item_version: ai_catalog_item_version)
  end

  let_it_be(:workflows_for_different_user, freeze: false) do
    create_list(:duo_workflows_workflow, 4, project: project, user: another_user)
  end

  let(:all_project_workflows) { workflows + workflows_project_2 }
  let(:all_namespace_workflows) { [namespace_level_workflow] }

  let(:fields) do
    <<~GRAPHQL
      pageInfo {
        hasPreviousPage
        hasNextPage
        endCursor
      }
      nodes {
        id,
        userId,
        projectId,
        project {
          id
          name
        },
        namespaceId,
        namespace {
          id
          name
        },
        humanStatus,
        goal,
        workflowDefinition,
        environment,
        createdAt,
        updatedAt,
        status,
        statusName,
        statusGroup,
        agentPrivilegesNames,
        preApprovedAgentPrivilegesNames,
        mcpEnabled
        incrementalCheckpointsEnabled
        allowAgentToRequestUser
        allowClientInjectedMcpTools
        archived
        stalled
        firstCheckpoint {
          checkpoint
          metadata
          threadTs
          workflowStatus
          duoMessages {
            content
            messageType
            status
            toolInfo
            timestamp
            correlationId
            role
            messageId
            additionalContext {
              id
              category
              content
              metadata
            }
          }
          lastDuoMessage {
            content
            messageId
          }
          checkpointWrites {
            id
            threadTs
            task
            idx
            channel
            writeType
            data
          }
        }
        latestCheckpoint {
          checkpoint
          metadata
          threadTs
          currentThread
          workflowStatus
          duoMessages {
            content
            messageType
            status
            toolInfo
            timestamp
            correlationId
            role
            messageId
            threadTs
            parentTs
            alternativeCount
            additionalContext {
              id
              category
              content
              metadata
            }
          }
          checkpointWrites {
            id
            threadTs
            task
            idx
            channel
            writeType
            data
          }
        }
        lastExecutorLogsUrl
        allExecutorLogsUrls
        aiCatalogItemVersionId
        agentName
        modelMetadataName
        modelMetadataIdentifier
        flowMetadataVersion
        flowMetadataId
        flowMetadataSchemaVersion
        sourceType
        sourceLink
        title
        summary
      }
    GRAPHQL
  end

  let(:variables) { nil }
  let(:current_user) { user }
  let(:query) { graphql_query_for('duoWorkflowWorkflows', variables, fields) }
  # Create a checkpoint for the first workflow to test the firstCheckpoint field
  let_it_be(:checkpoint, freeze: false) do
    workflow = workflows.first
    create(:duo_workflows_checkpoint, workflow: workflow, project: workflow.project)
  end

  def api(path, acting_user = nil, **options)
    return super if acting_user != user || options.except(:version).any?

    super(path, nil, **options, personal_access_token: user_api_token)
  end

  before do
    # Allow StageCheck for any project
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(any_args).and_return(false)
  end

  subject(:returned_workflows) { graphql_data.dig('duoWorkflowWorkflows', 'nodes') }

  context 'when duo workflow is not available' do
    # Anonymous requests are capped at GitlabSchema::DEFAULT_MAX_COMPLEXITY, so keep the
    # query minimal here since only emptiness of the result is being asserted.
    let(:fields) { 'nodes { id }' }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(any_args).and_return(false)
    end

    it 'returns an empty array' do
      post_graphql(query, current_user: nil)

      expect(returned_workflows).to be_empty
    end
  end

  context 'when duo workflow is available' do
    let_it_be(:non_member) { create(:user) }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(any_args).and_return(true)
    end

    context 'when user is not logged in' do
      # Anonymous requests are capped at GitlabSchema::DEFAULT_MAX_COMPLEXITY, so keep the
      # query minimal here since only emptiness of the result is being asserted.
      let(:fields) { 'nodes { id }' }

      it 'returns an empty array' do
        post_graphql(query, current_user: nil)

        expect(returned_workflows).to be_empty
      end
    end

    context 'when the user does not have access to the project' do
      let(:current_user) { non_member }

      it 'returns an empty array', :aggregate_failures do
        post_graphql(query, current_user: current_user)

        expect(response).to have_gitlab_http_status(:success)
        expect(graphql_errors).to be_nil
        expect(returned_workflows).to be_empty
      end
    end

    context 'when the user has access to the project and is allowed to use duo_agent_platform' do
      before do
        allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          allow(authorizer).to receive_messages(allowed_to_use?: true, allowed_to_use_for_resource?: true)
        end
      end

      it 'returns the workflows' do
        post_graphql(query, current_user: current_user)

        expect(response).to have_gitlab_http_status(:success)
        expect(graphql_errors).to be_nil

        expect(returned_workflows).not_to be_empty
        expect(returned_workflows.length).to eq(all_project_workflows.length + all_namespace_workflows.length)
        all_workflows_by_id = (all_project_workflows + all_namespace_workflows).index_by { |w| w.to_global_id.to_s }
        returned_workflows.each do |returned_workflow|
          matching_workflow = all_workflows_by_id[returned_workflow['id']]
          expect(matching_workflow).not_to be_nil
          expect(returned_workflow['userId']).to eq(user.to_global_id.to_s)

          if matching_workflow.project_level?
            expect(returned_workflow['projectId']).to eq(matching_workflow.project.to_global_id.to_s)
            expect(returned_workflow['project']['id']).to eq(matching_workflow.project.to_global_id.to_s)
            expect(returned_workflow['project']['name']).to eq(matching_workflow.project.name)
            expect(returned_workflow['namespaceId']).to be_nil
            expect(returned_workflow['namespace']).to be_nil
          elsif matching_workflow.namespace_level?
            expect(returned_workflow['projectId']).to be_nil
            expect(returned_workflow['project']).to be_nil
            expect(returned_workflow['namespaceId'])
              .to eq("gid://gitlab/Types::Namespace/#{matching_workflow.namespace.id}")
            expect(returned_workflow['namespace']['id']).to eq(matching_workflow.namespace.to_global_id.to_s)
            expect(returned_workflow['namespace']['name']).to eq(matching_workflow.namespace.name)
          end

          expect(returned_workflow['humanStatus']).to eq(matching_workflow.human_status_name)
          expect(returned_workflow['createdAt']).to eq(matching_workflow.created_at.iso8601)
          expect(returned_workflow['updatedAt']).to eq(matching_workflow.updated_at.iso8601)
          expect(returned_workflow['goal']).to eq("Fix pipeline")
          expect(returned_workflow['workflowDefinition']).to eq(matching_workflow.workflow_definition)
          expected_status = case matching_workflow
                            when stalled_workflow, non_stalled_workflow_with_checkpoint
                              "RUNNING"
                            else
                              "CREATED"
                            end
          expect(returned_workflow['status']).to eq(expected_status)
          expect(returned_workflow['statusName']).to eq(matching_workflow.status_name.to_s)
          expect(returned_workflow['statusGroup']).to eq(matching_workflow.status_group.to_s.upcase)
          expect(returned_workflow['agentPrivilegesNames']).to eq(["read_write_files"])
          expect(returned_workflow['preApprovedAgentPrivilegesNames']).to eq([])
          expect(returned_workflow['mcpEnabled']).to eq(matching_workflow.mcp_enabled?)
          expect(returned_workflow['incrementalCheckpointsEnabled'])
            .to eq(matching_workflow.incremental_checkpoints_enabled)
          expect(returned_workflow['allowAgentToRequestUser']).to eq(matching_workflow.allow_agent_to_request_user)
          expect(returned_workflow['lastExecutorLogsUrl']).to eq(matching_workflow.last_executor_logs_url)
          expect(returned_workflow['aiCatalogItemVersionId']).to eq(
            matching_workflow.ai_catalog_item_version&.to_global_id&.to_s
          )
          expect(returned_workflow['title']).to eq(matching_workflow.title)
          expect(returned_workflow['summary']).to eq(matching_workflow.summary)

          expect(returned_workflow).to have_key('firstCheckpoint')
        end
      end

      describe 'allowClientInjectedMcpTools' do
        # A project directly under the top-level group has the same record for namespace, group and
        # root_ancestor, so only a subgroup project can tell the resolver reads the root ancestor.
        let_it_be(:subgroup, freeze: false) { create(:group, parent: group) }
        let_it_be_with_reload(:subgroup_project) do
          create(:project, :public, group: subgroup, creator: another_user)
        end

        let_it_be(:subgroup_workflow, freeze: false) do
          create(:duo_workflows_workflow, project: subgroup_project, user: user)
        end

        let(:fields) { 'nodes { id allowClientInjectedMcpTools }' }

        def returned_nodes
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil

          graphql_data.dig('duoWorkflowWorkflows', 'nodes')
        end

        context 'when the flag is enabled for the root namespace' do
          before do
            stub_feature_flags(dap_allow_client_injected_mcp_tools: group)
          end

          it 'resolves through the schema rather than only on the type', :aggregate_failures do
            nodes = returned_nodes

            expect(nodes.pluck('id')).to include(subgroup_workflow.to_global_id.to_s)
            expect(nodes.pluck('allowClientInjectedMcpTools')).to all(be(true))
          end
        end

        context 'when the flag is disabled' do
          before do
            stub_feature_flags(dap_allow_client_injected_mcp_tools: false)
          end

          it 'resolves false', :aggregate_failures do
            nodes = returned_nodes

            expect(nodes).to be_present
            expect(nodes.pluck('allowClientInjectedMcpTools')).to all(be(false))
          end
        end
      end

      context 'with saved session approvals on a page of workflows' do
        let_it_be_with_reload(:approvals_project) do
          create(:project, :public, group: group, creator: another_user)
        end

        let(:fields) { 'nodes { id toolCallApproved(toolName: "run_command", toolCallArgs: "{\"command\":\"ls\"}") }' }
        let(:variables) { { project_path: approvals_project.full_path } }

        def create_approved_workflow
          approvals = Ai::DuoWorkflows::Workflow::ToolCallApprovals.new
          approvals.add_approval(tool_name: 'run_command', call_args: '{"command":"ls"}')
          create(:duo_workflows_workflow, project: approvals_project, user: user, environment: :web,
            tool_call_approvals: approvals.to_h)
        end

        def approved_flags
          graphql_data.dig('duoWorkflowWorkflows', 'nodes').pluck('toolCallApproved')
        end

        before do
          create(:ai_tool_rule, namespace: group, tool_name: 'read_file', web_access: :ask)
        end

        # The query cache serves the repeated rule lookups for workflows that share a container.
        it 'adds no uncached queries per workflow in the same project', :aggregate_failures do
          create_approved_workflow
          post_graphql(query, current_user: current_user) # warm up per-request caches

          control = ActiveRecord::QueryRecorder.new do
            post_graphql(query, current_user: current_user)
          end

          expect(approved_flags).to eq([true])

          2.times { create_approved_workflow }

          expect { post_graphql(query, current_user: current_user) }.not_to exceed_query_limit(control)
          expect(approved_flags).to match_array([true, true, true])
        end
      end

      context 'with incremental-only workflows' do
        let_it_be_with_reload(:incremental_project) do
          create(:project, :public, group: group, creator: another_user)
        end

        let(:fields) { 'nodes { id stalled }' }
        let(:variables) { { project_path: incremental_project.full_path } }

        # Writes a checkpoint header and no full checkpoint row, as
        # CreateCheckpointService does for incremental workflows.
        def create_incremental_workflow
          workflow = create(:duo_workflows_workflow, project: incremental_project, user: user,
            incremental_checkpoints_enabled: true)
          workflow.start!
          create(:duo_workflows_checkpoint_header, workflow: workflow, project: incremental_project)
          workflow
        end

        # Reads the response fresh: the `returned_workflows` subject memoizes.
        def stalled_flags
          graphql_data.dig('duoWorkflowWorkflows', 'nodes').pluck('stalled')
        end

        it 'reports a page of them as not stalled without an N+1', :aggregate_failures do
          create_incremental_workflow
          post_graphql(query, current_user: current_user) # warm up per-request caches

          control = ActiveRecord::QueryRecorder.new do
            post_graphql(query, current_user: current_user)
          end

          expect(stalled_flags).to eq([false])

          2.times { create_incremental_workflow }

          expect { post_graphql(query, current_user: current_user) }.not_to exceed_query_limit(control)
          expect(stalled_flags).to eq([false, false, false])
        end

        context 'when a single workflow is requested' do
          let(:variables) { { workflow_id: create_incremental_workflow.to_global_id.to_s } }

          it 'reports it as not stalled' do
            post_graphql(query, current_user: current_user)

            expect(stalled_flags).to eq([false])
          end
        end
      end

      describe 'aiCatalogItem field' do
        let_it_be(:catalog_project) { create(:project, :public, group: group, creator: another_user) }
        let_it_be(:catalog_item, freeze: false) { create(:ai_catalog_flow, :public) }
        let_it_be(:catalog_item_version) { create(:ai_catalog_flow_version, item: catalog_item) }

        let_it_be(:catalog_workflow) do
          create(:duo_workflows_workflow, project: catalog_project, user: user,
            ai_catalog_item_version: catalog_item_version)
        end

        let_it_be(:private_item, freeze: false) { create(:ai_catalog_flow) }
        let_it_be(:private_item_workflow) do
          create(:duo_workflows_workflow, project: catalog_project, user: user,
            ai_catalog_item_version: create(:ai_catalog_flow_version, item: private_item))
        end

        let_it_be(:plain_workflow) do
          create(:duo_workflows_workflow, project: catalog_project, user: user)
        end

        let(:fields) { 'nodes { id aiCatalogItem { id name webPath } }' }
        let(:variables) { { project_path: catalog_project.full_path } }

        # Reads the response fresh: the `returned_workflows` subject memoizes.
        def returned_item_for(workflow)
          graphql_data.dig('duoWorkflowWorkflows', 'nodes')
            .find { |node| node['id'] == workflow.to_global_id.to_s }['aiCatalogItem']
        end

        it 'resolves the catalog item for the session', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(graphql_errors).to be_nil
          expect(returned_item_for(catalog_workflow)).to match(
            'id' => catalog_item.to_global_id.to_s,
            'name' => catalog_item.name,
            'webPath' => "/explore/ai-catalog/flows/#{catalog_item.id}"
          )
          expect(returned_item_for(plain_workflow)).to be_nil
        end

        it 'returns nil when the user cannot read the item' do
          post_graphql(query, current_user: current_user)

          expect(returned_item_for(private_item_workflow)).to be_nil
        end

        def create_catalog_workflow
          item = create(:ai_catalog_flow, :public)
          create(:duo_workflows_workflow, project: catalog_project, user: user,
            ai_catalog_item_version: create(:ai_catalog_flow_version, item: item))
        end

        it 'resolves items for a page of workflows without an N+1' do
          create_catalog_workflow
          post_graphql(query, current_user: current_user) # warm up per-request caches

          control = ActiveRecord::QueryRecorder.new do
            post_graphql(query, current_user: current_user)
          end

          2.times { create_catalog_workflow }

          expect { post_graphql(query, current_user: current_user) }.not_to exceed_query_limit(control)
        end
      end

      describe 'flowTrigger field' do
        let_it_be(:trigger_project) { create(:project, :public, group: group, creator: another_user) }
        let_it_be(:trigger) { create(:ai_flow_trigger, project: trigger_project, description: 'Nightly triage') }

        let_it_be(:scheduled_workflow) do
          create(:duo_workflows_workflow, project: trigger_project, user: user, trigger_source: :scheduled,
            trigger_flow_trigger: trigger)
        end

        let_it_be(:event_workflow) do
          create(:duo_workflows_workflow, project: trigger_project, user: user, trigger_flow_trigger: trigger)
        end

        let_it_be(:deleted_trigger_workflow) do
          create(:duo_workflows_workflow, project: trigger_project, user: user, trigger_source: :scheduled,
            trigger_flow_trigger_id: non_existing_record_id)
        end

        let(:fields) { 'nodes { id triggerSource flowTrigger { description } }' }
        let(:variables) { { project_path: trigger_project.full_path } }

        def returned_node_for(workflow)
          graphql_data.dig('duoWorkflowWorkflows', 'nodes').find { |node| node['id'] == workflow.to_global_id.to_s }
        end

        it 'returns the trigger source and the trigger that started each session', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(graphql_errors).to be_nil
          expect(returned_node_for(scheduled_workflow)).to include(
            'triggerSource' => 'SCHEDULED', 'flowTrigger' => { 'description' => 'Nightly triage' }
          )
          expect(returned_node_for(event_workflow)).to include(
            'triggerSource' => 'HUMAN', 'flowTrigger' => { 'description' => 'Nightly triage' }
          )
          expect(returned_node_for(deleted_trigger_workflow)).to include('flowTrigger' => nil)
        end

        it 'resolves triggers across projects without an N+1' do
          all_query = graphql_query_for('duoWorkflowWorkflows', nil, fields)
          post_graphql(all_query, current_user: current_user) # warm up per-request caches

          control = ActiveRecord::QueryRecorder.new do
            post_graphql(all_query, current_user: current_user)
          end

          other_project = create(:project, :public, group: group)
          create(:duo_workflows_workflow, project: other_project, user: user, trigger_source: :scheduled,
            trigger_flow_trigger: create(:ai_flow_trigger, project: other_project))

          expect { post_graphql(all_query, current_user: current_user) }.not_to exceed_query_limit(control)
        end

        context 'when the user can read the session but not the trigger' do
          let_it_be(:reporter) { create(:user, reporter_of: trigger_project) }
          let_it_be(:reporter_workflow) do
            create(:duo_workflows_workflow, project: trigger_project, user: reporter, environment: :ide,
              execution_mode: :client, workflow_definition: 'developer/v1', trigger_flow_trigger: trigger)
          end

          let(:current_user) { reporter }
          let(:variables) { { workflow_id: reporter_workflow.to_global_id.to_s } }

          before do
            allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(trigger_project, :agentic_chat)
              .and_return(true)
          end

          it 'returns a null trigger', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(graphql_errors).to be_nil
            expect(returned_node_for(reporter_workflow)).to include('flowTrigger' => nil)
          end
        end

        context 'when a project-only developer reads a trigger inherited from the top-level group' do
          let_it_be(:project_developer) { create(:user, developer_of: trigger_project) }
          let_it_be(:inherited_trigger) do
            create(:ai_flow_trigger, :for_inheritance_consumer, group: group, description: 'Inherited triage')
          end

          let_it_be(:inherited_trigger_workflow) do
            create(:duo_workflows_workflow, project: trigger_project, user: project_developer,
              trigger_flow_trigger: inherited_trigger)
          end

          let(:current_user) { project_developer }

          before do
            enable_ai_catalog
          end

          it 'returns the trigger' do
            post_graphql(query, current_user: current_user)

            expect(returned_node_for(inherited_trigger_workflow))
              .to include('flowTrigger' => { 'description' => 'Inherited triage' })
          end

          it 'resolves inherited triggers across projects without an N+1' do
            all_query = graphql_query_for('duoWorkflowWorkflows', nil, fields)
            post_graphql(all_query, current_user: current_user) # warm up per-request caches

            control = ActiveRecord::QueryRecorder.new do
              post_graphql(all_query, current_user: current_user)
            end

            other_project = create(:project, :public, group: group, developers: [project_developer])
            create(:duo_workflows_workflow, project: other_project, user: project_developer,
              trigger_flow_trigger: create(:ai_flow_trigger, :for_inheritance_consumer, group: group))

            expect { post_graphql(all_query, current_user: current_user) }.not_to exceed_query_limit(control)
          end

          context 'when the user is a project reporter' do
            let_it_be(:project_reporter) { create(:user, reporter_of: trigger_project) }
            let_it_be(:reporter_workflow) do
              create(:duo_workflows_workflow, project: trigger_project, user: project_reporter, environment: :ide,
                execution_mode: :client, workflow_definition: 'developer/v1', trigger_flow_trigger: inherited_trigger)
            end

            let(:current_user) { project_reporter }
            let(:variables) { { workflow_id: reporter_workflow.to_global_id.to_s } }

            before do
              allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(trigger_project, :agentic_chat)
                .and_return(true)
            end

            it 'returns a null trigger', :aggregate_failures do
              post_graphql(query, current_user: current_user)

              expect(graphql_errors).to be_nil
              expect(returned_node_for(reporter_workflow)).to include('flowTrigger' => nil)
            end
          end
        end
      end

      describe 'the user flows list query' do
        let_it_be(:list_user) { create(:user, developer_of: group) }
        let_it_be(:list_project) { create(:project, :public, group: group) }

        let(:current_user) { list_user }
        let(:variables) { { first: 20 } }
        # Tables this resolver preloads for the page. Shared WorkItem code still
        # costs a few queries per distinct project, so the total is not compared.
        let(:batched_tables) { %w[issues merge_requests users project_features project_settings projects routes] }
        let(:query) do
          get_graphql_query_as_string(
            'ai/duo_agents_platform/graphql/queries/get_user_agent_flow.query.graphql', ee: true
          )
        end

        # A workflow links either a work item or a merge request, so create one of each.
        def create_linked_workflows(project = list_project)
          create(:duo_workflows_workflow, project: project, user: list_user,
            work_item: create(:work_item, project: project))
          create(:duo_workflows_workflow, project: project, user: list_user,
            merge_request: create(:merge_request, :unique_branches, source_project: project))
        end

        def create_awaiting_input_workflow
          workflow = create(:duo_workflows_workflow, :input_required, project: list_project, user: list_user)
          workload = create(:ci_workload, pipeline: create(:ci_pipeline, :success, project: list_project),
            project: list_project)
          workflow.workflows_workloads.create!(workload: workload, project: list_project)
        end

        # Reads the response fresh: the `returned_workflows` subject memoizes.
        def returned_nodes
          graphql_data.dig('duoWorkflowWorkflows', 'edges').pluck('node')
        end

        def record_queries
          post_graphql(query, current_user: current_user, variables: variables) # warm up per-request caches

          ActiveRecord::QueryRecorder.new(skip_cached: false) do
            post_graphql(query, current_user: current_user, variables: variables)
          end
        end

        def queries_on(recorder, table)
          recorder.log.count { |sql| sql.include?(%(FROM "#{table}")) }
        end

        it 'resolves a page of flows with linked work items and merge requests without an N+1',
          :aggregate_failures do
          create_linked_workflows
          control = record_queries

          expect(graphql_errors).to be_nil
          expect(returned_nodes.size).to eq(2)

          2.times { create_linked_workflows }

          expect { post_graphql(query, current_user: current_user, variables: variables) }
            .not_to exceed_all_query_limit(control)
          expect(returned_nodes.size).to eq(6)
          expect(returned_nodes.count { |node| node.dig('workItem', 'webPath').present? }).to eq(3)
          expect(returned_nodes.count { |node| node.dig('mergeRequest', 'webPath').present? }).to eq(3)
        end

        it 'checks resumeDuoWorkflow for flows awaiting input without an N+1', :aggregate_failures do
          create_awaiting_input_workflow
          control = record_queries

          expect(graphql_errors).to be_nil
          expect(returned_nodes.size).to eq(1)

          2.times { create_awaiting_input_workflow }

          expect { post_graphql(query, current_user: current_user, variables: variables) }
            .not_to exceed_all_query_limit(control)
          expect(returned_nodes.size).to eq(3)
          expect(returned_nodes.map { |node| node.dig('userPermissions', 'resumeDuoWorkflow') }).to all(be(true))
        end

        context 'when sendDuoWorkflowMessage is selected for idle sessions' do
          let(:query) do
            graphql_query_for(
              'duoWorkflowWorkflows', variables, 'nodes { id userPermissions { sendDuoWorkflowMessage } }'
            )
          end

          def create_idle_ci_workflow
            workflow = create(:duo_workflows_workflow, :idle, project: list_project, user: list_user)
            workload = create(:ci_workload, pipeline: create(:ci_pipeline, :success, project: list_project),
              project: list_project)
            workflow.workflows_workloads.create!(workload: workload, project: list_project)
          end

          it 'checks it without an N+1', :aggregate_failures do
            create_idle_ci_workflow
            control = record_queries

            expect(graphql_errors).to be_nil

            2.times { create_idle_ci_workflow }

            expect { post_graphql(query, current_user: current_user, variables: variables) }
              .not_to exceed_all_query_limit(control)
            nodes = graphql_data.dig('duoWorkflowWorkflows', 'nodes')
            expect(nodes.size).to eq(3)
            expect(nodes.map { |node| node.dig('userPermissions', 'sendDuoWorkflowMessage') }).to all(be(true))
          end
        end

        context 'when permissions are selected for idle Workhorse chat sessions over MCP' do
          let(:query) do
            graphql_query_for(
              'duoWorkflowWorkflows', variables,
              'nodes { id userPermissions { sendDuoWorkflowMessage resumeDuoWorkflow } }'
            )
          end

          def create_idle_mcp_chat_workflow
            create(:duo_workflows_workflow, :idle, project: list_project, user: list_user,
              workflow_definition: 'analytics_agent/v1', source_type: :mcp)
          end

          it 'checks them for idle sessions without an N+1', :aggregate_failures do
            create_idle_mcp_chat_workflow
            control = record_queries

            expect(graphql_errors).to be_nil

            2.times { create_idle_mcp_chat_workflow }

            expect { post_graphql(query, current_user: current_user, variables: variables) }
              .not_to exceed_all_query_limit(control)
            expect(graphql_data.dig('duoWorkflowWorkflows', 'nodes').size).to eq(3)
          end
        end

        it 'batches the preloaded rows across flows in different projects', :aggregate_failures do
          create_linked_workflows(create(:project, :public, group: group))
          control = record_queries

          2.times { create_linked_workflows(create(:project, :public, group: group)) }
          recorder = record_queries

          expect(returned_nodes.size).to eq(6)
          batched_tables.each do |table|
            expect(queries_on(recorder, table)).to eq(queries_on(control, table)), table
          end
        end

        context 'when the linked resources are not selected' do
          let(:query) { graphql_query_for('duoWorkflowWorkflows', variables, 'nodes { id title }') }

          it 'does not preload them', :aggregate_failures do
            create_linked_workflows
            recorder = record_queries

            expect(graphql_data.dig('duoWorkflowWorkflows', 'nodes').size).to eq(2)
            %w[issues merge_requests project_features].each do |table|
              expect(queries_on(recorder, table)).to eq(0), table
            end
            expect(recorder.log.grep(/"routes"."source_type" = 'Project'/)).to be_empty
          end
        end
      end

      context 'with the project_path argument' do
        let(:variables) { { project_path: project.full_path } }

        it 'returns only the workflows for that project owned by that user', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil

          expect(returned_workflows.length).to eq(workflows.length)
          returned_workflows.each do |returned_workflow|
            expect(returned_workflow['userId']).to eq(user.to_global_id.to_s)
          end
        end
      end

      context 'with the project_id argument' do
        let(:variables) { { project_id: project_2.to_global_id.to_s } }

        it 'returns only the workflows for that project owned by that user', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil

          expect(returned_workflows.pluck('id')).to match_array(workflows_project_2.map { |w| w.to_global_id.to_s })
        end

        context 'when the project does not exist' do
          let(:variables) { { project_id: "gid://gitlab/Project/#{non_existing_record_id}" } }

          it 'returns an empty array' do
            post_graphql(query, current_user: current_user)

            expect(returned_workflows).to be_empty
          end
        end
      end

      context 'with the work_item_iid argument' do
        let_it_be(:work_item) { create(:work_item, project: project_2) }
        let_it_be(:work_item_link) do
          create(:duo_workflows_workflow_work_item, workflow: workflows_project_2.first, work_item: work_item)
        end

        let(:variables) { { project_id: project_2.to_global_id.to_s, work_item_iid: work_item.iid.to_s } }

        it 'returns only the workflows linked to that work item', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(graphql_errors).to be_nil
          expect(returned_workflows.pluck('id')).to eq([workflows_project_2.first.to_global_id.to_s])
        end

        context 'with the project_path argument instead of project_id' do
          let(:variables) { { project_path: project_2.full_path, work_item_iid: work_item.iid.to_s } }

          it 'returns only the workflows linked to that work item', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(graphql_errors).to be_nil
            expect(returned_workflows.pluck('id')).to eq([workflows_project_2.first.to_global_id.to_s])
          end
        end

        context 'without the project_id argument' do
          let(:variables) { { work_item_iid: work_item.iid.to_s } }

          it 'returns an error' do
            post_graphql(query, current_user: current_user)

            expect_graphql_errors_to_include(/\AworkItemIid requires projectId or projectPath\.\z/)
          end
        end

        context 'with a blank project_path argument' do
          let(:variables) { { project_path: '', work_item_iid: work_item.iid.to_s } }

          it 'returns an error' do
            post_graphql(query, current_user: current_user)

            expect_graphql_errors_to_include(/\AworkItemIid requires projectId or projectPath\.\z/)
          end
        end

        where(:work_item_iid) { %w[abc 12abc] }

        with_them do
          let(:variables) { { project_id: project_2.to_global_id.to_s, work_item_iid: work_item_iid } }

          it 'returns an error' do
            post_graphql(query, current_user: current_user)

            expect_graphql_errors_to_include(/\AworkItemIid must be a number\.\z/)
          end
        end
      end

      context 'with the merge_request_iid argument' do
        let_it_be(:merge_request) { create(:merge_request, source_project: project_2) }
        let_it_be(:merge_request_link) do
          create(:duo_workflows_workflow_merge_request,
            workflow: workflows_project_2.first, merge_request: merge_request)
        end

        let(:variables) { { project_id: project_2.to_global_id.to_s, merge_request_iid: merge_request.iid.to_s } }

        it 'returns only the workflows linked to that merge request', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(graphql_errors).to be_nil
          expect(returned_workflows.pluck('id')).to eq([workflows_project_2.first.to_global_id.to_s])
        end

        context 'with the project_path argument instead of project_id' do
          let(:variables) { { project_path: project_2.full_path, merge_request_iid: merge_request.iid.to_s } }

          it 'returns only the workflows linked to that merge request', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(graphql_errors).to be_nil
            expect(returned_workflows.pluck('id')).to eq([workflows_project_2.first.to_global_id.to_s])
          end
        end

        context 'without the project_id argument' do
          let(:variables) { { merge_request_iid: merge_request.iid.to_s } }

          it 'returns an error' do
            post_graphql(query, current_user: current_user)

            expect_graphql_errors_to_include(/\AmergeRequestIid requires projectId or projectPath\.\z/)
          end
        end

        context 'with a blank project_path argument' do
          let(:variables) { { project_path: '', merge_request_iid: merge_request.iid.to_s } }

          it 'returns an error' do
            post_graphql(query, current_user: current_user)

            expect_graphql_errors_to_include(/\AmergeRequestIid requires projectId or projectPath\.\z/)
          end
        end

        where(:merge_request_iid) { %w[abc 12abc] }

        with_them do
          let(:variables) { { project_id: project_2.to_global_id.to_s, merge_request_iid: merge_request_iid } }

          it 'returns an error' do
            post_graphql(query, current_user: current_user)

            expect_graphql_errors_to_include(/\AmergeRequestIid must be a number\.\z/)
          end
        end
      end

      context 'when scoped under a project' do
        let_it_be(:project_fields, freeze: false) do
          <<~GRAPHQL
            duoWorkflowWorkflows {
              nodes {
                id
              }
            }
          GRAPHQL
        end

        let_it_be(:project_query, freeze: false) do
          graphql_query_for('project', { full_path: project.full_path }, project_fields)
        end

        it 'returns .from_pipeline workflows for the project', :aggregate_failures do
          post_graphql(project_query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil

          project_workflows = graphql_data.dig("project", "duoWorkflowWorkflows", "nodes")
          expect(project_workflows.length).to eq(2)

          expected_workflows = Ai::DuoWorkflows::Workflow.for_project(project).from_pipeline
          expected_global_ids = expected_workflows.map { |workflow| workflow.to_global_id.to_s }
          project_workflows_ids = project_workflows.pluck("id")

          expect(expected_global_ids).to match_array(project_workflows_ids)
        end

        it 'does not hide created CLI sessions unless the filter is requested', :aggregate_failures do
          workflow = create(:duo_workflows_workflow, :duo_cli, :created, project: project, user: user,
            environment: :web, workflow_definition: :convert_to_gitlab_ci)

          post_graphql(project_query, current_user: current_user)

          expect(graphql_errors).to be_nil
          expect(graphql_data.dig('project', 'duoWorkflowWorkflows', 'nodes').pluck('id'))
            .to include(workflow.to_global_id.to_s)
        end

        context 'with the work_item_iid argument and no project_id' do
          let_it_be(:work_item) { create(:work_item, project: project) }
          let_it_be(:work_item_workflow) do
            create(:duo_workflows_workflow, project: project, user: user, environment: :web).tap do |workflow|
              create(:duo_workflows_workflow_work_item, workflow: workflow, work_item: work_item)
            end
          end

          let(:work_item_project_fields) do
            "duoWorkflowWorkflows(workItemIid: \"#{work_item.iid}\") { nodes { id } }"
          end

          let(:work_item_project_query) do
            graphql_query_for('project', { full_path: project.full_path }, work_item_project_fields)
          end

          it 'filters on the work item in that project', :aggregate_failures do
            post_graphql(work_item_project_query, current_user: current_user)

            expect(graphql_errors).to be_nil
            expect(graphql_data.dig('project', 'duoWorkflowWorkflows', 'nodes').pluck('id'))
              .to eq([work_item_workflow.to_global_id.to_s])
          end
        end

        context 'with the merge_request_iid argument and no project_id' do
          let_it_be(:merge_request) { create(:merge_request, source_project: project) }
          let_it_be(:merge_request_workflow) do
            create(:duo_workflows_workflow, project: project, user: user, environment: :web,
              merge_request: merge_request)
          end

          let(:merge_request_project_fields) do
            "duoWorkflowWorkflows(mergeRequestIid: \"#{merge_request.iid}\") { nodes { id } }"
          end

          let(:merge_request_project_query) do
            graphql_query_for('project', { full_path: project.full_path }, merge_request_project_fields)
          end

          it 'filters on the merge request in that project', :aggregate_failures do
            post_graphql(merge_request_project_query, current_user: current_user)

            expect(graphql_errors).to be_nil
            expect(graphql_data.dig('project', 'duoWorkflowWorkflows', 'nodes').pluck('id'))
              .to eq([merge_request_workflow.to_global_id.to_s])
          end
        end
      end

      context 'with the environment argument' do
        context 'when environment argument is web' do
          let(:variables) { { environment: :WEB } }

          it 'returns only workflows with web environment', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil

            expect(returned_workflows.length).to eq(1)
            returned_workflows.each do |returned_workflow|
              expect(returned_workflow['environment']).to eq("WEB")
            end
          end
        end

        context 'when environment argument is not given' do
          let(:variables) { {} }

          it 'returns workflows independent of environment', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil

            expect(returned_workflows.length).to eq(all_project_workflows.length + all_namespace_workflows.length)
          end
        end
      end

      context 'when the list contains empty CLI sessions' do
        let(:fields) { 'nodes { id } pageInfo { endCursor hasNextPage hasPreviousPage }' }
        let(:variables) do
          { search: 'CLI placeholder filtering', sort: :UPDATED_DESC, exclude_created_interactive_cli_sessions: true }
        end

        let_it_be(:empty_cli_session) do
          create(:duo_workflows_workflow, :duo_cli, :created, project: project, user: user,
            goal: 'CLI placeholder filtering', updated_at: 1.minute.ago)
        end

        let_it_be(:empty_acp_session) do
          create(:duo_workflows_workflow, :created, project: project, user: user,
            source_type: :duo_cli_acp, goal: 'CLI placeholder filtering', updated_at: 2.minutes.ago)
        end

        let_it_be(:started_cli_session) do
          create(:duo_workflows_workflow, :duo_cli, :running, project: project, user: user,
            goal: 'CLI placeholder filtering', updated_at: 3.minutes.ago)
        end

        let_it_be(:headless_session) do
          create(:duo_workflows_workflow, :created, project: project, user: user,
            source_type: :duo_cli_run, goal: 'CLI placeholder filtering', updated_at: 4.minutes.ago)
        end

        let_it_be(:legacy_session) do
          create(:duo_workflows_workflow, :created, project: project, user: user,
            source_type: nil, goal: 'CLI placeholder filtering', updated_at: 5.minutes.ago)
        end

        it 'hides empty CLI sessions from the list', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(graphql_errors).to be_nil
          expect(returned_workflows.pluck('id')).to eq(
            [started_cli_session, headless_session, legacy_session].map { |workflow| workflow.to_global_id.to_s }
          )
        end

        context 'when the filter is omitted or disabled' do
          it 'keeps created CLI sessions visible', :aggregate_failures do
            [variables.except(:exclude_created_interactive_cli_sessions),
              variables.merge(exclude_created_interactive_cli_sessions: false)].each do |unfiltered_variables|
              unfiltered_query = graphql_query_for('duoWorkflowWorkflows', unfiltered_variables, fields)
              post_graphql(unfiltered_query, current_user: current_user)

              expect(graphql_errors).to be_nil
              expect(graphql_data.dig('duoWorkflowWorkflows', 'nodes').pluck('id')).to eq(
                [empty_cli_session, empty_acp_session, started_cli_session, headless_session, legacy_session]
                  .map { |workflow| workflow.to_global_id.to_s }
              )
            end
          end
        end

        it 'filters the user sessions page query', :aggregate_failures do
          web_query = get_graphql_query_as_string(
            'ai/duo_agents_platform/graphql/queries/get_user_agent_flow.query.graphql', ee: true
          )
          post_graphql(web_query, current_user: current_user,
            variables: { search: 'CLI placeholder filtering', sort: 'UPDATED_DESC' })

          expect(graphql_errors).to be_nil
          ids = graphql_data.dig('duoWorkflowWorkflows', 'edges').pluck('node').pluck('id')
          expect(ids).to match_array(
            [started_cli_session, headless_session, legacy_session].map { |workflow| workflow.to_global_id.to_s }
          )
        end

        it 'filters the inbox All query', :aggregate_failures do
          web_query = get_graphql_query_as_string(
            'ai/duo_agents_platform/graphql/queries/get_user_agent_flow_inbox.query.graphql', ee: true
          )
          post_graphql(web_query, current_user: current_user,
            variables: { search: 'CLI placeholder filtering', sort: 'UPDATED_DESC' })

          expect(graphql_errors).to be_nil
          ids = graphql_data.dig('all', 'edges').pluck('node').pluck('id')
          expect(ids).to match_array(
            [started_cli_session, headless_session, legacy_session].map { |workflow| workflow.to_global_id.to_s }
          )
        end

        context 'when the backend does not support the filter argument' do
          let(:introduced_version) { Gitlab::VersionInfo.new(19, 6, 0) }
          let(:backend_version) { introduced_version }
          # Keep the historical directive here because Housekeeper removes it from frontend queries.
          let(:version_directive) { %(@gl_introduced(version: "#{introduced_version}")) }
          let(:filter_argument) do
            Resolvers::Ai::DuoWorkflows::WorkflowsResolver.arguments['excludeCreatedInteractiveCliSessions']
          end

          before do
            allow(filter_argument).to receive(:visible?).and_return(false)
            allow(Gitlab).to receive(:version_info).and_return(backend_version)
          end

          where(:query_field, :response_key) do
            [
              ['duoWorkflowWorkflows', 'duoWorkflowWorkflows'],
              ['all: duoWorkflowWorkflows', 'all']
            ]
          end

          with_them do
            let(:compatibility_query) do
              <<~GRAPHQL
                query HistoricalCliSessionList($search: String) {
                  #{query_field}(
                    search: $search
                    excludeCreatedInteractiveCliSessions: true
                  ) #{version_directive} {
                    edges {
                      node {
                        id
                      }
                    }
                  }
                }
              GRAPHQL
            end

            let(:compatibility_variables) { { search: 'CLI placeholder filtering' } }

            shared_examples 'an unfiltered compatibility response' do
              it 'returns the existing sessions without GraphQL errors', :aggregate_failures do
                post_graphql(compatibility_query, current_user: current_user, variables: compatibility_variables)

                expect(graphql_errors).to be_nil
                ids = graphql_data.dig(response_key, 'edges').pluck('node').pluck('id')
                expect(ids).to match_array(
                  [empty_cli_session, empty_acp_session, started_cli_session, headless_session, legacy_session]
                    .map { |workflow| workflow.to_global_id.to_s }
                )
              end
            end

            it_behaves_like 'an unfiltered compatibility response'

            context 'when the backend is in the previous milestone' do
              let(:backend_version) { Gitlab::VersionInfo.new(19, 5, 0) }

              it_behaves_like 'an unfiltered compatibility response'
            end

            context 'without the parent version directive' do
              let(:version_directive) { '' }

              it 'rejects the new argument' do
                post_graphql(compatibility_query, current_user: current_user, variables: compatibility_variables)

                expect_graphql_errors_to_include(/doesn't accept argument 'excludeCreatedInteractiveCliSessions'/)
              end
            end

            context 'when the introduction milestone has passed' do
              let(:backend_version) { Gitlab::VersionInfo.new(19, 7, 0) }

              it 'rejects the new argument' do
                post_graphql(compatibility_query, current_user: current_user, variables: compatibility_variables)

                expect_graphql_errors_to_include(/doesn't accept argument 'excludeCreatedInteractiveCliSessions'/)
              end
            end
          end
        end

        context 'when ids is explicitly null' do
          let(:variables) { super().merge(ids: nil) }

          it 'still hides empty CLI sessions', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(graphql_errors).to be_nil
            expect(returned_workflows.pluck('id')).to eq(
              [started_cli_session, headless_session, legacy_session].map { |workflow| workflow.to_global_id.to_s }
            )
          end
        end

        context 'when searching by an empty session number' do
          let(:variables) { super().merge(search: "##{empty_cli_session.id}") }

          it 'hides the empty session', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(graphql_errors).to be_nil
            expect(returned_workflows).to be_empty
          end
        end

        context 'when filtering by created status' do
          let(:variables) { super().merge(statuses: [:CREATED]) }

          it 'still hides empty CLI sessions', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(graphql_errors).to be_nil
            expect(returned_workflows.pluck('id')).to eq(
              [headless_session, legacy_session].map { |workflow| workflow.to_global_id.to_s }
            )
          end
        end

        context 'when excluding headless CLI sessions' do
          let(:variables) { super().merge(exclude_source_types: [:DUO_CLI_RUN]) }

          it 'applies both the source exclusion and empty-session filter', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(graphql_errors).to be_nil
            expect(returned_workflows.pluck('id')).to eq(
              [started_cli_session, legacy_session].map { |workflow| workflow.to_global_id.to_s }
            )
          end
        end

        context 'when filtering by project path' do
          let(:variables) { super().merge(project_path: project.full_path) }

          before_all do
            create(:duo_workflows_workflow, :duo_cli, :running, project: project_2, user: user,
              goal: 'CLI placeholder filtering')
          end

          it 'hides empty sessions and excludes other projects', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(graphql_errors).to be_nil
            expect(returned_workflows.pluck('id')).to eq(
              [started_cli_session, headless_session, legacy_session].map { |workflow| workflow.to_global_id.to_s }
            )
          end
        end

        it 'filters sessions before pagination', :aggregate_failures do
          first_page = graphql_query_for('duoWorkflowWorkflows', variables.merge(first: 2), fields)
          post_graphql(first_page, current_user: current_user)

          expect(graphql_errors).to be_nil
          expect(returned_workflows.pluck('id')).to eq(
            [started_cli_session, headless_session].map { |workflow| workflow.to_global_id.to_s }
          )

          page_info = graphql_data.dig('duoWorkflowWorkflows', 'pageInfo')
          expect(page_info['hasNextPage']).to be(true)

          second_page = graphql_query_for('duoWorkflowWorkflows',
            variables.merge(first: 2, after: page_info['endCursor']), fields)
          post_graphql(second_page, current_user: current_user)

          expect(graphql_errors).to be_nil
          expect(graphql_data.dig('duoWorkflowWorkflows', 'nodes').pluck('id')).to eq(
            [legacy_session.to_global_id.to_s]
          )
          expect(graphql_data.dig('duoWorkflowWorkflows', 'pageInfo', 'hasNextPage')).to be(false)
          expect(graphql_data.dig('duoWorkflowWorkflows', 'pageInfo', 'hasPreviousPage')).to be(true)
        end

        context 'when fetching an empty session by workflowId' do
          let(:variables) { super().merge(workflow_id: empty_cli_session.to_global_id.to_s) }

          it 'still returns the requested session', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(graphql_errors).to be_nil
            expect(returned_workflows.pluck('id')).to eq([empty_cli_session.to_global_id.to_s])
          end
        end

        context 'when fetching empty sessions by ids' do
          let_it_be(:other_users_session) do
            create(:duo_workflows_workflow, :duo_cli, :created, project: project, user: another_user)
          end

          let(:variables) do
            ids = [empty_cli_session, empty_acp_session, other_users_session].map do |workflow|
              workflow.to_global_id.to_s
            end

            super().merge(ids: ids)
          end

          it 'returns the requested sessions owned by the user', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(graphql_errors).to be_nil
            expect(returned_workflows.pluck('id')).to match_array(
              [empty_cli_session, empty_acp_session].map { |workflow| workflow.to_global_id.to_s }
            )
          end
        end
      end

      context 'with the excludeSourceTypes argument' do
        let_it_be(:cli_workflow, freeze: false) do
          create(:duo_workflows_workflow, :duo_cli, :input_required, project: project, user: user)
        end

        let_it_be(:legacy_input_required_workflow, freeze: false) do
          create(:duo_workflows_workflow, :input_required, project: project, user: user, source_type: nil)
        end

        let(:fields) { 'nodes { id }' }
        let(:variables) { { exclude_source_types: [:DUO_CLI_INTERACTIVE], statuses: [:INPUT_REQUIRED] } }

        it 'drops the excluded source and keeps rows without a source type', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil
          expect(returned_workflows.pluck('id')).to include(legacy_input_required_workflow.to_global_id.to_s)
          expect(returned_workflows.pluck('id')).not_to include(cli_workflow.to_global_id.to_s)
        end
      end

      context 'with the workflow_id argument' do
        let(:specific_workflow) { workflows.first }
        let(:variables) { { workflow_id: specific_workflow.to_global_id.to_s } }

        before do
          # Ensure the checkpoint is associated with the specific workflow
          specific_workflow.reload
        end

        it 'returns only the specified workflow', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil

          expect(returned_workflows.length).to eq(1)
          expect(returned_workflows.first['id']).to eq(specific_workflow.to_global_id.to_s)
          expect(returned_workflows.first['userId']).to eq(user.to_global_id.to_s)
          expect(returned_workflows.first['projectId']).to eq(specific_workflow.project.to_global_id.to_s)
          expect(returned_workflows.first['project']['id']).to eq(specific_workflow.project.to_global_id.to_s)
          expect(returned_workflows.first['project']['name']).to eq(specific_workflow.project.name)
          expect(returned_workflows.first['namespaceId']).to be_nil
          expect(returned_workflows.first['namespace']).to be_nil
          expect(returned_workflows.first['goal']).to eq("Fix pipeline")
          expect(returned_workflows.first['workflowDefinition']).to eq("software_development")
          expect(returned_workflows.first['status']).to eq("CREATED")
          expect(returned_workflows.first['statusName']).to eq(specific_workflow.status_name.to_s)
          expect(returned_workflows.first['agentPrivilegesNames']).to eq(["read_write_files"])
          expect(returned_workflows.first['preApprovedAgentPrivilegesNames']).to eq([])
          expect(returned_workflows.first['mcpEnabled']).to eq(
            specific_workflow.project.root_ancestor.duo_workflow_mcp_enabled)
          expect(returned_workflows.first['allowAgentToRequestUser']).to eq(
            specific_workflow.allow_agent_to_request_user
          )
          expect(returned_workflows.first['lastExecutorLogsUrl']).not_to be_nil
          expect(returned_workflows.first['lastExecutorLogsUrl']).to eq(
                                                                       specific_workflow.last_executor_logs_url
                                                                     )
          expect(returned_workflows.first['allExecutorLogsUrls']).to eq(
                                                                       specific_workflow.all_executor_logs_urls
                                                                     )
          expect(returned_workflows.first['aiCatalogItemVersionId']).to eq(
            specific_workflow.ai_catalog_item_version&.to_global_id&.to_s
          )
          expect(returned_workflows.first).to have_key('firstCheckpoint')
        end

        context 'when a Reporter owns a project-scoped client-executed workflow' do
          let_it_be(:reporter) { create(:user, reporter_of: project) }
          let_it_be(:specific_workflow) do
            create(:duo_workflows_workflow, project: project, user: reporter,
              environment: :ide, execution_mode: :client, workflow_definition: 'developer/v1')
          end

          let(:current_user) { reporter }
          let(:fields) { 'nodes { id }' }

          before do
            allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(false)
            allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :agentic_chat).and_return(true)
          end

          it 'returns the workflow', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil
            expect(returned_workflows.pluck('id')).to contain_exactly(specific_workflow.to_global_id.to_s)
          end

          context 'when another eligible Reporter queries it' do
            let(:current_user) { create(:user, reporter_of: project) }

            it 'returns WORKFLOW_NOT_FOUND', :aggregate_failures do
              post_graphql(query, current_user: current_user)

              expect(response).to have_gitlab_http_status(:success)
              error = json_response['errors'].first
              expect(error['message']).to eq('Workflow not found')
              expect(error['extensions']['code']).to eq('WORKFLOW_NOT_FOUND')
            end
          end
        end

        context 'when a Reporter owns a namespace-scoped client-executed workflow' do
          let_it_be(:reporter) { create(:user, reporter_of: group) }
          let_it_be(:specific_workflow) do
            create(:duo_workflows_workflow, namespace: group, project: nil, user: reporter,
              environment: :ide, execution_mode: :client, workflow_definition: 'developer/v1')
          end

          let(:current_user) { reporter }
          let(:fields) { 'nodes { id namespaceId projectId }' }

          before do
            allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(group, :duo_workflow).and_return(false)
            allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(group, :agentic_chat).and_return(true)
          end

          it 'returns the workflow', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil
            expect(returned_workflows.pluck('id')).to contain_exactly(specific_workflow.to_global_id.to_s)
            expect(returned_workflows.first['namespaceId']).to eq("gid://gitlab/Types::Namespace/#{group.id}")
            expect(returned_workflows.first['projectId']).to be_nil
          end
        end

        context 'when checkpoint has duo messages with message_id and additional_context' do
          before do
            checkpoint.update!(checkpoint: {
              'channel_values' => {
                'ui_chat_log' => [
                  {
                    'content' => 'hello',
                    'message_type' => 'user',
                    'status' => 'success',
                    'tool_info' => nil,
                    'timestamp' => '2025-11-25T21:10:57.734182+00:00',
                    'correlation_id' => 'corr-abc',
                    'role' => nil,
                    'message_id' => 'msg-integration-1',
                    'additional_context' => [
                      {
                        'id' => 'ctx-1',
                        'category' => 'file',
                        'content' => 'file contents here',
                        'metadata' => { 'path' => 'README.md' }
                      }
                    ]
                  }
                ]
              }
            })
          end

          it 'returns message_id and additional_context in duoMessages', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)

            messages = returned_workflows.first.dig('firstCheckpoint', 'duoMessages')
            expect(messages).to be_present
            expect(messages.first['messageId']).to eq('msg-integration-1')
            expect(messages.first['additionalContext']).to eq([
              {
                'id' => 'ctx-1',
                'category' => 'FILE',
                'content' => 'file contents here',
                'metadata' => { 'path' => 'README.md' }
              }
            ])
          end
        end

        context 'when checkpoint has multiple duo messages' do
          before do
            checkpoint.update!(checkpoint: {
              'channel_values' => {
                'ui_chat_log' => [
                  { 'content' => 'first', 'message_id' => 'msg-1' },
                  { 'content' => 'second', 'message_id' => 'msg-2' },
                  { 'content' => 'latest', 'message_id' => 'msg-3' }
                ]
              }
            })
          end

          it 'returns only the most recent message in lastDuoMessage', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)

            last_message = returned_workflows.first.dig('firstCheckpoint', 'lastDuoMessage')
            expect(last_message['content']).to eq('latest')
            expect(last_message['messageId']).to eq('msg-3')
          end
        end

        context 'when checkpoint has checkpoint writes' do
          let_it_be(:checkpoint_write, freeze: false) do
            create(:duo_workflows_checkpoint_write, workflow: checkpoint.workflow, thread_ts: checkpoint.thread_ts,
              project: checkpoint.workflow.project)
          end

          it 'returns the checkpoint writes in checkpointWrites', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)

            writes = returned_workflows.first.dig('firstCheckpoint', 'checkpointWrites')
            expect(writes).to contain_exactly(
              {
                'id' => checkpoint_write.to_global_id.to_s,
                'threadTs' => checkpoint_write.thread_ts,
                'task' => checkpoint_write.task,
                'idx' => checkpoint_write.idx,
                'channel' => checkpoint_write.channel,
                'writeType' => checkpoint_write.write_type,
                'data' => checkpoint_write.data
              }
            )
          end

          context 'when the flow keeps only metadata' do
            before do
              ::Ai::DuoWorkflows::Workflow.where(id: checkpoint.workflow_id)
                .update_all(workflow_definition: ::Ai::Catalog::FoundationalFlow::BL_SECURITY_FLOW_REFERENCE)
            end

            it 'returns no checkpoint writes' do
              post_graphql(query, current_user: current_user)

              expect(returned_workflows.first.dig('firstCheckpoint', 'checkpointWrites')).to eq([])
            end
          end
        end

        context 'when the user does not have access to the workflow' do
          let(:current_user) { non_member }
          let(:specific_workflow) { workflows_for_different_user.first }

          it 'returns a not-found error with WORKFLOW_NOT_FOUND code to avoid revealing resource existence',
            :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            error = json_response['errors'].first
            expect(error['message']).to eq('Workflow not found')
            expect(error['extensions']['code']).to eq('WORKFLOW_NOT_FOUND')
          end

          context 'when the workflow is a private messaging session of another user' do
            let(:specific_workflow) do
              create(:duo_workflows_workflow, project: project, user: another_user,
                messaging_callback_context: { 'adapter' => 'slack' })
            end

            it 'returns not found, indistinguishable from a nonexistent workflow', :aggregate_failures do
              post_graphql(query, current_user: current_user)

              expect(response).to have_gitlab_http_status(:success)
              error = json_response['errors'].first
              expect(error['message']).to eq('Workflow not found')
              expect(error['extensions']['code']).to eq('WORKFLOW_NOT_FOUND')
            end
          end
        end

        context 'when the user has exceeded the unauthorized access rate limit' do
          let_it_be(:specific_workflow) { workflows_for_different_user.first }

          let(:current_user) { non_member }

          before do
            allow(::Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
            allow(::Gitlab::ApplicationRateLimiter).to receive(:throttled?)
              .with(:duo_workflow_unauthorized_access,
                scope: { user: current_user, duo_workflow: specific_workflow.id.to_s })
              .and_return(true)
          end

          it 'returns a too many requests error without the permission error code', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            error = json_response['errors'].first
            expect(error['message']).to eq('Too many requests.')
            expect(error.dig('extensions', 'code')).to be_nil
          end
        end

        context 'when the workflow does not exist' do
          let(:variables) { { workflow_id: "gid://gitlab/Ai::DuoWorkflows::Workflow/#{non_existent_record_id}" } }
          let(:non_existent_record_id) { 999999 }

          it 'returns the same WORKFLOW_NOT_FOUND error as an unauthorized access to avoid ' \
            'revealing resource existence', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            error = json_response['errors'].first
            expect(error['message']).to eq('Workflow not found')
            expect(error['extensions']['code']).to eq('WORKFLOW_NOT_FOUND')
          end

          it 'is rate limited identically to an existing forbidden workflow to avoid an enumeration oracle',
            :aggregate_failures do
            allow(::Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
            allow(::Gitlab::ApplicationRateLimiter).to receive(:throttled?)
              .with(:duo_workflow_unauthorized_access,
                scope: { user: current_user, duo_workflow: non_existent_record_id.to_s })
              .and_return(true)

            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            error = json_response['errors'].first
            expect(error['message']).to eq('Too many requests.')
            expect(error.dig('extensions', 'code')).to be_nil
          end
        end

        context 'with namespace-level workflow' do
          let(:variables) { { workflow_id: namespace_level_workflow.to_global_id.to_s } }

          it 'returns only the specified workflow', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil

            expect(returned_workflows.length).to eq(1)
            expect(returned_workflows.first['id']).to eq(namespace_level_workflow.to_global_id.to_s)
            expect(returned_workflows.first['userId']).to eq(user.to_global_id.to_s)
            expect(returned_workflows.first['projectId']).to be_nil
            expect(returned_workflows.first['project']).to be_nil
            expect(returned_workflows.first['namespaceId'])
              .to eq("gid://gitlab/Types::Namespace/#{namespace_level_workflow.namespace.id}")
            expect(returned_workflows.first['namespace']['id'])
              .to eq(namespace_level_workflow.namespace.to_global_id.to_s)
            expect(returned_workflows.first['namespace']['name']).to eq(namespace_level_workflow.namespace.name)
          end
        end
      end

      context 'with a session with multiple branches (retries)' do
        # Say 2 was "retried" and Say 3/Say 4 were sent in the retry.
        # Say 3 was choosen, and Say 5 was sent to continue the branch.
        #
        #   Say 1              say_1     <- root
        #     1                answer_1  <- say_1
        #       Say 2          say_2     <- answer_1  (abandoned)
        #         2            answer_2  <- say_2
        #       Say 3          say_3     <- answer_1
        #         3            answer_3  <- say_3
        #           Say 5      say_5     <- answer_3
        #             5        answer_5  <- say_5
        #       Say 4          say_4     <- answer_1  (abandoned)
        #         4            answer_4  <- say_4
        let_it_be(:ts) do
          {
            root: '1f192411-91bf-6baf-bfff-b4779a56d807',
            say_1: '1f192411-91c3-6881-8000-e4befb64000c',
            answer_1: '1f192411-a2ba-6327-8001-222f6d14dde7',
            say_2: '1f192411-de85-670e-8002-c1a157799d0f',
            answer_2: '1f192412-0e7a-6f11-8003-5b1c2d3e4f50',
            say_3: '1f192413-729b-64be-8002-039f395ff2c8',
            answer_3: '1f192413-b136-6be0-8003-d085c4c28c04',
            say_4: '1f192413-dbfd-6cb7-8002-0c5c638e5999',
            answer_4: '1f192413-ef1b-68ef-8003-e497bd22eb13',
            say_5: '1f192415-a967-6c60-8004-a9eb76960a4d',
            answer_5: '1f192415-b616-6f5c-8005-397267e5a102'
          }
        end

        let_it_be_with_reload(:forked_workflow) do
          create(:duo_workflows_workflow, project: project, user: user,
            incremental_checkpoints_enabled: true)
        end

        let(:variables) { { workflow_id: forked_workflow.to_global_id.to_s } }

        def msg(content, message_type)
          { 'content' => content, 'message_type' => message_type }
        end

        # A checkpoint as the gateway writes it under incremental checkpoints: a header
        # carrying the lineage, plus a zlib-compressed ui_chat_log delta.
        def add_checkpoint(thread_ts, parent_ts, version: nil, messages: [])
          create(:duo_workflows_checkpoint_header, workflow: forked_workflow,
            thread_ts: thread_ts, parent_ts: parent_ts, current_thread: 0)
          create(:duo_workflows_checkpoint, workflow: forked_workflow, project: project,
            thread_ts: thread_ts, parent_ts: parent_ts, current_thread: 0)
          return if messages.empty?

          create(:duo_workflows_checkpoint_blob, workflow: forked_workflow, thread_ts: thread_ts,
            current_thread: 0, channel: 'ui_chat_log', version: version, step_action: 'conversation',
            data: Zlib::Deflate.deflate(Gitlab::Json.dump(messages)))
        end

        before_all do
          add_checkpoint(ts[:root], nil)
          add_checkpoint(ts[:say_1], ts[:root], version: '1', messages: [msg('Say 1', 'user')])
          add_checkpoint(ts[:answer_1], ts[:say_1], version: '2', messages: [msg('1', 'agent')])
          # Channel versions replay after a fork, so the abandoned branches reuse the
          # versions of the branch that replaced them.
          add_checkpoint(ts[:say_2], ts[:answer_1], version: '3', messages: [msg('Say 2', 'user')])
          add_checkpoint(ts[:answer_2], ts[:say_2], version: '4', messages: [msg('2', 'agent')])
          add_checkpoint(ts[:say_4], ts[:answer_1], version: '3', messages: [msg('Say 4', 'user')])
          add_checkpoint(ts[:answer_4], ts[:say_4], version: '4', messages: [msg('4', 'agent')])
          add_checkpoint(ts[:say_3], ts[:answer_1], version: '3', messages: [msg('Say 3', 'user')])
          add_checkpoint(ts[:answer_3], ts[:say_3], version: '4', messages: [msg('3', 'agent')])
          add_checkpoint(ts[:say_5], ts[:answer_3], version: '5', messages: [msg('Say 5', 'user')])
          add_checkpoint(ts[:answer_5], ts[:say_5], version: '6', messages: [msg('5', 'agent')])
        end

        it 'serves currentThread so a resuming client can restore the compaction group' do
          # https://gitlab.com/gitlab-org/gitlab/-/issues/619496: the writer resets this
          # counter when its process restarts, so it has to read the server's value back.
          create(:duo_workflows_checkpoint_header, workflow: forked_workflow,
            thread_ts: 'ts-compacted', parent_ts: ts[:answer_5], current_thread: 3)

          post_graphql(query, current_user: current_user)

          expect(graphql_errors).to be_nil
          expect(returned_workflows.first.dig('latestCheckpoint', 'currentThread')).to eq(3)
        end

        it 'returns only the messages of the branch the latest checkpoint descends from' do
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil

          contents = returned_workflows.first.dig('latestCheckpoint', 'duoMessages').pluck('content')

          expect(contents).to eq(['Say 1', '1', 'Say 3', '3', 'Say 5', '5'])
          # The retried turns and their answers are never rendered.
          expect(contents).to exclude('Say 2', '2', 'Say 4', '4')
        end

        it 'stamps every message with the checkpoint that introduced it and its fork point' do
          post_graphql(query, current_user: current_user)

          messages = returned_workflows.first.dig('latestCheckpoint', 'duoMessages')

          expect(messages.map { |message| message.values_at('content', 'threadTs', 'parentTs') }).to eq(
            [
              ['Say 1', ts[:say_1], ts[:root]],
              ['1', ts[:answer_1], ts[:say_1]],
              ['Say 3', ts[:say_3], ts[:answer_1]],
              ['3', ts[:answer_3], ts[:say_3]],
              ['Say 5', ts[:say_5], ts[:answer_3]],
              ['5', ts[:answer_5], ts[:say_5]]
            ]
          )
        end

        it 'counts the abandoned attempts on the user message of the retried turn' do
          post_graphql(query, current_user: current_user)

          messages = returned_workflows.first.dig('latestCheckpoint', 'duoMessages')

          # Say 3 replaced Say 2 and was itself retried as Say 4, so its turn has two
          # alternatives. Answers carry no count -- the user message anchors the turn.
          expect(messages.map { |message| message.values_at('content', 'alternativeCount') }).to eq(
            [['Say 1', 0], ['1', nil], ['Say 3', 2], ['3', nil], ['Say 5', 0], ['5', nil]]
          )
        end

        context 'when reading the chat log through messages' do
          def messages_query(arguments)
            graphql_query_for('duoWorkflowWorkflows', variables, <<~GRAPHQL)
              nodes {
                latestCheckpoint {
                  messages(#{arguments}) {
                    nodes { content threadTs }
                    pageInfo { hasPreviousPage hasNextPage startCursor }
                  }
                }
              }
            GRAPHQL
          end

          def messages_page
            graphql_data_at('duoWorkflowWorkflows', 'nodes', 0, 'latestCheckpoint', 'messages')
          end

          it 'returns the newest messages with last and pages back to older ones with before' do
            post_graphql(messages_query('last: 2'), current_user: current_user)

            expect(graphql_errors).to be_nil
            expect(messages_page['nodes'].pluck('content')).to eq(['Say 5', '5'])
            expect(messages_page['pageInfo']).to include('hasPreviousPage' => true, 'hasNextPage' => false)

            cursor = messages_page.dig('pageInfo', 'startCursor')
            post_graphql(messages_query(%(last: 2, before: "#{cursor}")), current_user: current_user)

            expect(graphql_errors).to be_nil
            expect(messages_page['nodes'].pluck('content')).to eq(['Say 3', '3'])
            expect(messages_page['pageInfo']).to include('hasPreviousPage' => true, 'hasNextPage' => true)
          end

          it 'stamps paginated messages like duoMessages does' do
            post_graphql(messages_query('last: 1'), current_user: current_user)

            expect(messages_page['nodes']).to eq([{ 'content' => '5', 'threadTs' => ts[:answer_5] }])
          end

          context 'with kinds' do
            def kinds_query(arguments)
              graphql_query_for('duoWorkflowWorkflows', variables, <<~GRAPHQL)
                nodes {
                  latestCheckpoint {
                    messages(#{arguments}) {
                      nodes { content kind }
                      pageInfo { hasPreviousPage startCursor }
                    }
                  }
                }
              GRAPHQL
            end

            it 'returns only messages of the given kinds and pages back within them' do
              post_graphql(kinds_query('kinds: [PROMPT], last: 2'), current_user: current_user)

              expect(graphql_errors).to be_nil
              expect(messages_page['nodes']).to eq([
                { 'content' => 'Say 3', 'kind' => 'PROMPT' },
                { 'content' => 'Say 5', 'kind' => 'PROMPT' }
              ])
              expect(messages_page['pageInfo']).to include('hasPreviousPage' => true)

              cursor = messages_page.dig('pageInfo', 'startCursor')
              post_graphql(kinds_query(%(kinds: [PROMPT], last: 2, before: "#{cursor}")), current_user: current_user)

              expect(graphql_errors).to be_nil
              expect(messages_page['nodes'].pluck('content')).to eq(['Say 1'])
              expect(messages_page['pageInfo']).to include('hasPreviousPage' => false)
            end

            it 'returns the whole chat log with the kind of each message when kinds is empty' do
              post_graphql(kinds_query('kinds: []'), current_user: current_user)

              expect(graphql_errors).to be_nil
              expect(messages_page['nodes'].pluck('kind'))
                .to eq(%w[PROMPT RESPONSE PROMPT RESPONSE PROMPT RESPONSE])
            end

            context 'when the session is waiting on an approval request' do
              before do
                add_checkpoint('ts-request', ts[:answer_5], version: '7', messages: [
                  msg('Run it?', 'request').merge('tool_info' => { 'name' => 'run_command' })
                ])
              end

              it 'filters the request out unless includePendingRequests is given' do
                post_graphql(kinds_query('kinds: [PROMPT]'), current_user: current_user)

                expect(graphql_errors).to be_nil
                expect(messages_page['nodes'].pluck('content')).to eq(['Say 1', 'Say 3', 'Say 5'])

                post_graphql(kinds_query('kinds: [PROMPT], includePendingRequests: true'), current_user: current_user)

                expect(graphql_errors).to be_nil
                expect(messages_page['nodes']).to eq([
                  { 'content' => 'Say 1', 'kind' => 'PROMPT' },
                  { 'content' => 'Say 3', 'kind' => 'PROMPT' },
                  { 'content' => 'Say 5', 'kind' => 'PROMPT' },
                  { 'content' => 'Run it?', 'kind' => 'RESPONSE' }
                ])
              end
            end

            context 'when session_details_enhancements is disabled' do
              before do
                stub_feature_flags(session_details_enhancements: false)
              end

              it 'rejects the kinds argument, even when empty' do
                post_graphql(kinds_query('kinds: [PROMPT]'), current_user: current_user)

                expect(graphql_errors).to include(
                  a_hash_including('message' => include('session_details_enhancements'))
                )

                post_graphql(kinds_query('kinds: []'), current_user: current_user)

                expect(graphql_errors).to include(
                  a_hash_including('message' => include('session_details_enhancements'))
                )
              end

              it 'returns a null kind' do
                post_graphql(kinds_query('last: 1'), current_user: current_user)

                expect(graphql_errors).to be_nil
                expect(messages_page['nodes']).to match_array([{ 'content' => '5', 'kind' => nil }])
              end
            end
          end

          context 'with search' do
            it 'returns only the messages containing the term, ignoring case, and pages back within them' do
              post_graphql(messages_query('search: "SAY", last: 2'), current_user: current_user)

              expect(graphql_errors).to be_nil
              expect(messages_page['nodes'].pluck('content')).to eq(['Say 3', 'Say 5'])
              expect(messages_page['pageInfo']).to include('hasPreviousPage' => true)

              cursor = messages_page.dig('pageInfo', 'startCursor')
              post_graphql(messages_query(%(search: "SAY", last: 2, before: "#{cursor}")), current_user: current_user)

              expect(graphql_errors).to be_nil
              expect(messages_page['nodes'].pluck('content')).to eq(['Say 1'])
              expect(messages_page['pageInfo']).to include('hasPreviousPage' => false)
            end

            it 'combines with kinds' do
              post_graphql(messages_query('search: "3", kinds: [RESPONSE]'), current_user: current_user)

              expect(graphql_errors).to be_nil
              expect(messages_page['nodes'].pluck('content')).to eq(['3'])
            end

            it 'keeps only the pending request when kinds drops the message that answered an earlier one' do
              add_checkpoint('ts-answered', ts[:answer_5], version: '7', messages: [
                msg('Run it?', 'request').merge('tool_info' => { 'name' => 'run_command' }),
                msg('', 'tool').merge('tool_info' => { 'name' => 'run_command', 'args' => { 'command' => 'ls' } }),
                msg('Deploy?', 'request').merge('tool_info' => { 'name' => 'run_command' })
              ])

              post_graphql(
                messages_query('search: "say 5", kinds: [PROMPT, RESPONSE], includePendingRequests: true'),
                current_user: current_user
              )

              expect(graphql_errors).to be_nil
              expect(messages_page['nodes'].pluck('content')).to eq(['Say 5', 'Deploy?'])
            end

            it 'rejects a term longer than 255 characters' do
              post_graphql(messages_query(%(search: "#{'a' * 256}")), current_user: current_user)

              expect(graphql_errors).to include(a_hash_including('message' => include('255')))
            end

            it 'returns the whole chat log when the term is blank' do
              post_graphql(messages_query('search: " "'), current_user: current_user)

              expect(graphql_errors).to be_nil
              expect(messages_page['nodes'].pluck('content')).to eq(['Say 1', '1', 'Say 3', '3', 'Say 5', '5'])
            end

            it 'matches the tool name and arguments of tool messages' do
              add_checkpoint('ts-tool', ts[:answer_5], version: '7', messages: [
                msg('', 'tool').merge('tool_info' => { 'name' => 'read_file', 'args' => { 'path' => 'app/user.rb' } })
              ])

              post_graphql(messages_query('search: "user.rb"'), current_user: current_user)

              expect(graphql_errors).to be_nil
              expect(messages_page['nodes'].pluck('content')).to eq([''])
            end

            context 'when the session is waiting on an approval request' do
              before do
                add_checkpoint('ts-request', ts[:answer_5], version: '7', messages: [
                  msg('Run it?', 'request').merge('tool_info' => { 'name' => 'run_command' })
                ])
              end

              it 'keeps the request only when includePendingRequests is given' do
                post_graphql(messages_query('search: "say"'), current_user: current_user)

                expect(graphql_errors).to be_nil
                expect(messages_page['nodes'].pluck('content')).to eq(['Say 1', 'Say 3', 'Say 5'])

                post_graphql(messages_query('search: "say", includePendingRequests: true'), current_user: current_user)

                expect(graphql_errors).to be_nil
                expect(messages_page['nodes'].pluck('content')).to eq(['Say 1', 'Say 3', 'Say 5', 'Run it?'])
              end
            end

            context 'when session_details_enhancements is disabled' do
              before do
                stub_feature_flags(session_details_enhancements: false)
              end

              it 'rejects the search argument' do
                post_graphql(messages_query('search: "say"'), current_user: current_user)

                expect(graphql_errors).to include(
                  a_hash_including('message' => include('session_details_enhancements'))
                )
              end
            end
          end
        end

        context 'when duoMessages is capped' do
          before do
            stub_const('Types::Ai::DuoWorkflows::WorkflowEventType::DUO_MESSAGES_CAP', 2)
          end

          it 'returns only the newest messages' do
            post_graphql(query, current_user: current_user)

            expect(returned_workflows.first.dig('latestCheckpoint', 'duoMessages').pluck('content'))
              .to eq(['Say 5', '5'])
          end

          it 'returns the whole chat log when duo_workflow_cap_duo_messages is disabled' do
            stub_feature_flags(duo_workflow_cap_duo_messages: false)

            post_graphql(query, current_user: current_user)

            expect(returned_workflows.first.dig('latestCheckpoint', 'duoMessages').pluck('content'))
              .to eq(['Say 1', '1', 'Say 3', '3', 'Say 5', '5'])
          end
        end
      end

      context 'when a page of sessions reads its chat logs from incremental blobs' do
        let_it_be_with_reload(:list_project) do
          create(:project, :public, group: group, creator: another_user)
        end

        let(:fields) { 'nodes { id latestCheckpoint { threadTs duoMessages { content } } }' }
        let(:variables) { { project_path: list_project.full_path } }

        # A session whose chat log lives in blobs: a chain of two checkpoints, each
        # with its own ui_chat_log delta, as CreateCheckpointService writes them.
        def create_incremental_session(name)
          workflow = create(:duo_workflows_workflow, project: list_project, user: user,
            incremental_checkpoints_enabled: true)
          create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: "#{name}-ts-1", parent_ts: nil)
          create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: "#{name}-ts-2",
            parent_ts: "#{name}-ts-1")

          [["#{name}-ts-1", "#{name} question", '1'], ["#{name}-ts-2", "#{name} answer", '2']]
            .each do |thread_ts, content, version|
            create(:duo_workflows_checkpoint_blob, workflow: workflow, thread_ts: thread_ts,
              channel: 'ui_chat_log', version: version, step_action: 'conversation',
              data: Zlib::Deflate.deflate(Gitlab::Json.dump([{ 'content' => content, 'message_type' => 'user' }])))
          end

          workflow
        end

        # Reads the response fresh per request; keyed by id, the page order is not
        # what is under test.
        def returned_messages
          graphql_data.dig('duoWorkflowWorkflows', 'nodes').to_h do |node|
            [node['id'], node.dig('latestCheckpoint', 'duoMessages')&.pluck('content')]
          end
        end

        it 'folds each row from its own chain with a constant number of checkpoint queries', :aggregate_failures do
          session_a = create_incremental_session('a')
          session_b = create_incremental_session('b')
          session_c = create_incremental_session('c')
          post_graphql(query, current_user: current_user) # warm up per-request caches

          recorder = ActiveRecord::QueryRecorder.new do
            post_graphql(query, current_user: current_user)
          end

          # One latest-header fetch + one ancestry pluck on headers; one chat-log
          # count + one chain fetch on blobs, however many rows are on the page.
          expect(recorder.log.grep(/p_duo_workflows_checkpoint_headers/).size).to eq(2)
          expect(recorder.log.grep(/p_duo_workflows_checkpoint_blobs/).size).to eq(2)
          expect(returned_messages).to eq(
            session_a.to_global_id.to_s => ['a question', 'a answer'],
            session_b.to_global_id.to_s => ['b question', 'b answer'],
            session_c.to_global_id.to_s => ['c question', 'c answer']
          )
        end

        context 'with the chat histories cached', :use_clean_rails_memory_store_caching do
          let_it_be_with_reload(:session_a) { create_incremental_session('a') }
          let_it_be_with_reload(:session_b) { create_incremental_session('b') }

          before do
            post_graphql(query, current_user: current_user)
          end

          it 'serves every row without reading blob data', :aggregate_failures do
            recorder = ActiveRecord::QueryRecorder.new do
              post_graphql(query, current_user: current_user)
            end

            # The chat-log count, with no chain fetch.
            blob_queries = recorder.log.grep(/p_duo_workflows_checkpoint_blobs/)
            expect(blob_queries.size).to eq(1)
            expect(blob_queries).to all(exclude('"p_duo_workflows_checkpoint_blobs".*'))
            expect(returned_messages).to eq(
              session_a.to_global_id.to_s => ['a question', 'a answer'],
              session_b.to_global_id.to_s => ['b question', 'b answer']
            )
          end

          it 'adds a checkpoint written after the history was cached' do
            create(:duo_workflows_checkpoint_header, workflow: session_a, thread_ts: 'a-ts-3', parent_ts: 'a-ts-2')
            create(:duo_workflows_checkpoint_blob, workflow: session_a, thread_ts: 'a-ts-3',
              channel: 'ui_chat_log', version: '3', step_action: 'conversation',
              data: Zlib::Deflate.deflate(Gitlab::Json.dump([{ 'content' => 'a follow-up' }])))

            post_graphql(query, current_user: current_user)

            expect(returned_messages[session_a.to_global_id.to_s]).to eq(['a question', 'a answer', 'a follow-up'])
          end

          context 'when the page also reads an older checkpoint of the same session' do
            let(:fields) do
              'nodes { id latestCheckpoint { duoMessages { content } } firstCheckpoint { duoMessages { content } } }'
            end

            it 'folds none of the blobs loaded for it into the cached history', :aggregate_failures do
              post_graphql(query, current_user: current_user)

              node = graphql_data.dig('duoWorkflowWorkflows', 'nodes')
                .find { |row| row['id'] == session_a.to_global_id.to_s }
              expect(node.dig('latestCheckpoint', 'duoMessages').pluck('content')).to eq(['a question', 'a answer'])
              expect(node.dig('firstCheckpoint', 'duoMessages').pluck('content')).to eq(['a question'])
            end
          end
        end

        it 'serves a page mixing blob-read, legacy, and headerless sessions', :aggregate_failures do
          blob_session = create_incremental_session('a')
          legacy_session = create(:duo_workflows_workflow, project: list_project, user: user)
          create(:duo_workflows_checkpoint, :ui_chat_log, workflow: legacy_session, project: list_project)
          headerless_session = create(:duo_workflows_workflow, project: list_project, user: user,
            incremental_checkpoints_enabled: true)

          post_graphql(query, current_user: current_user)

          expect(graphql_errors).to be_nil
          expect(returned_messages).to eq(
            blob_session.to_global_id.to_s => ['a question', 'a answer'],
            legacy_session.to_global_id.to_s => ['hi'],
            headerless_session.to_global_id.to_s => nil
          )
        end

        context 'when every row selects firstCheckpoint' do
          let(:fields) { 'nodes { id firstCheckpoint { threadTs } }' }

          def returned_first_thread_ts
            graphql_data.dig('duoWorkflowWorkflows', 'nodes').to_h do |node|
              [node['id'], node.dig('firstCheckpoint', 'threadTs')]
            end
          end

          it 'loads the oldest header per row with a constant number of header queries', :aggregate_failures do
            session_a = create_incremental_session('a')
            session_b = create_incremental_session('b')
            session_c = create_incremental_session('c')
            post_graphql(query, current_user: current_user) # warm up per-request caches

            recorder = ActiveRecord::QueryRecorder.new do
              post_graphql(query, current_user: current_user)
            end

            # One newest-header fetch for the read gate and one oldest-header
            # fetch, however many rows are on the page. No blob is read.
            expect(recorder.log.grep(/p_duo_workflows_checkpoint_headers/).size).to eq(2)
            expect(recorder.log.grep(/p_duo_workflows_checkpoint_blobs/)).to be_empty
            expect(returned_first_thread_ts).to eq(
              session_a.to_global_id.to_s => 'a-ts-1',
              session_b.to_global_id.to_s => 'b-ts-1',
              session_c.to_global_id.to_s => 'c-ts-1'
            )
          end

          it 'serves a page mixing blob-read, legacy, and headerless sessions', :aggregate_failures do
            blob_session = create_incremental_session('a')
            legacy_session = create(:duo_workflows_workflow, project: list_project, user: user)
            create(:duo_workflows_checkpoint, workflow: legacy_session, project: list_project, thread_ts: 'legacy-ts')
            headerless_session = create(:duo_workflows_workflow, project: list_project, user: user,
              incremental_checkpoints_enabled: true)

            post_graphql(query, current_user: current_user)

            expect(graphql_errors).to be_nil
            expect(returned_first_thread_ts).to eq(
              blob_session.to_global_id.to_s => 'a-ts-1',
              legacy_session.to_global_id.to_s => 'legacy-ts',
              headerless_session.to_global_id.to_s => nil
            )
          end

          context 'with a checkpoint_ns argument alongside the default lineage' do
            let(:fields) do
              'nodes { id firstCheckpoint { threadTs } subagent: firstCheckpoint(checkpointNs: "sub") { threadTs } }'
            end

            it 'serves each lineage its own oldest header', :aggregate_failures do
              session = create_incremental_session('a')
              create(:duo_workflows_checkpoint_header, workflow: session, thread_ts: 'sub-ts-1',
                parent_ts: nil, checkpoint_ns: 'sub')
              create(:duo_workflows_checkpoint_header, workflow: session, thread_ts: 'sub-ts-2',
                parent_ts: 'sub-ts-1', checkpoint_ns: 'sub')

              post_graphql(query, current_user: current_user)

              expect(graphql_errors).to be_nil
              node = graphql_data.dig('duoWorkflowWorkflows', 'nodes').first
              expect(node.dig('firstCheckpoint', 'threadTs')).to eq('a-ts-1')
              expect(node.dig('subagent', 'threadTs')).to eq('sub-ts-1')
            end
          end
        end

        context 'when every row selects latestCheckpoint { lastDuoMessage }' do
          let(:fields) { 'nodes { id latestCheckpoint { lastDuoMessage { content } } }' }

          def returned_last_messages
            graphql_data.dig('duoWorkflowWorkflows', 'nodes').to_h do |node|
              [node['id'], node.dig('latestCheckpoint', 'lastDuoMessage', 'content')]
            end
          end

          it 'reads the newest message per row with a constant number of checkpoint queries', :aggregate_failures do
            session_a = create_incremental_session('a')
            session_b = create_incremental_session('b')
            session_c = create_incremental_session('c')
            post_graphql(query, current_user: current_user) # warm up per-request caches

            recorder = ActiveRecord::QueryRecorder.new do
              post_graphql(query, current_user: current_user)
            end

            # One newest-header fetch and one newest-blob-per-workflow fetch. Each newest
            # blob belongs to the row's checkpoint, so no ancestor chain is loaded.
            expect(recorder.log.grep(/p_duo_workflows_checkpoint_headers/).size).to eq(1)
            expect(recorder.log.grep(/p_duo_workflows_checkpoint_blobs/).size).to eq(1)
            expect(returned_last_messages).to eq(
              session_a.to_global_id.to_s => 'a answer',
              session_b.to_global_id.to_s => 'b answer',
              session_c.to_global_id.to_s => 'c answer'
            )
          end

          it 'serves a page mixing blob-read, legacy, and headerless sessions', :aggregate_failures do
            blob_session = create_incremental_session('a')
            legacy_session = create(:duo_workflows_workflow, project: list_project, user: user)
            create(:duo_workflows_checkpoint, :ui_chat_log, workflow: legacy_session, project: list_project)
            headerless_session = create(:duo_workflows_workflow, project: list_project, user: user,
              incremental_checkpoints_enabled: true)
            chatless_session = create(:duo_workflows_workflow, project: list_project, user: user,
              incremental_checkpoints_enabled: true)
            create(:duo_workflows_checkpoint_header, workflow: chatless_session, thread_ts: 'chatless-ts',
              parent_ts: nil)

            post_graphql(query, current_user: current_user)

            expect(graphql_errors).to be_nil
            expect(returned_last_messages).to eq(
              blob_session.to_global_id.to_s => 'a answer',
              legacy_session.to_global_id.to_s => 'hi',
              headerless_session.to_global_id.to_s => nil,
              chatless_session.to_global_id.to_s => nil
            )
          end

          it 'keeps each row to its own session when two sessions share a thread_ts', :aggregate_failures do
            sessions = %w[first second].map do |content|
              workflow = create(:duo_workflows_workflow, project: list_project, user: user,
                incremental_checkpoints_enabled: true)
              create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'shared-ts', parent_ts: nil)
              create(:duo_workflows_checkpoint_blob, workflow: workflow, thread_ts: 'shared-ts',
                channel: 'ui_chat_log', version: '1', step_action: 'conversation',
                data: Zlib::Deflate.deflate(Gitlab::Json.dump([{ 'content' => content, 'message_type' => 'user' }])))
              workflow
            end

            post_graphql(query, current_user: current_user)

            expect(returned_last_messages).to include(
              sessions.first.to_global_id.to_s => 'first',
              sessions.second.to_global_id.to_s => 'second'
            )
          end

          # A chain of headers under one workflow, each with an optional ui_chat_log delta.
          def create_session_with_chain(headers)
            create(:duo_workflows_workflow, project: list_project, user: user,
              incremental_checkpoints_enabled: true).tap do |workflow|
              headers.each do |thread_ts, parent_ts, content|
                create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: thread_ts, parent_ts: parent_ts)
                next unless content

                create(:duo_workflows_checkpoint_blob, workflow: workflow, thread_ts: thread_ts,
                  channel: 'ui_chat_log', version: thread_ts, step_action: 'conversation',
                  data: Zlib::Deflate.deflate(Gitlab::Json.dump([{ 'content' => content, 'message_type' => 'user' }])))
              end
            end
          end

          it 'returns nil for a session without chat blobs in one blob query', :aggregate_failures do
            session = create_session_with_chain([['c-ts-1', nil, nil]])

            recorder = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: current_user) }

            expect(returned_last_messages[session.to_global_id.to_s]).to be_nil
            expect(recorder.log.grep(/p_duo_workflows_checkpoint_blobs/).size).to eq(1)
          end

          it 'falls back to an ancestor when the newest checkpoint wrote no chat delta' do
            session = create_session_with_chain([['p-ts-1', nil, 'question'], ['p-ts-2', 'p-ts-1', nil]])

            post_graphql(query, current_user: current_user)

            expect(returned_last_messages[session.to_global_id.to_s]).to eq('question')
          end

          it 'loads the ancestor chain when the newest chat delta is further up', :aggregate_failures do
            session = create_session_with_chain(
              [['g-ts-1', nil, 'question'], ['g-ts-2', 'g-ts-1', nil], ['g-ts-3', 'g-ts-2', nil]]
            )

            recorder = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: current_user) }

            expect(returned_last_messages[session.to_global_id.to_s]).to eq('question')
            expect(recorder.log.grep(/p_duo_workflows_checkpoint_headers/).size).to eq(2)
          end

          it 'ignores a newer blob on a sibling branch outside the row chain' do
            # The latest header is s-ts-9; the s-ts-5 sibling's blob is created last, so it has the higher id.
            session = create_session_with_chain(
              [['s-ts-1', nil, 'question'], %w[s-ts-9 s-ts-1 answer], %w[s-ts-5 s-ts-1 sibling]]
            )

            post_graphql(query, current_user: current_user)

            expect(returned_last_messages[session.to_global_id.to_s]).to eq('answer')
          end

          context 'when a row also selects firstCheckpoint { lastDuoMessage }' do
            let(:fields) do
              <<~GRAPHQL
                nodes { id firstCheckpoint { lastDuoMessage { content } }
                  latestCheckpoint { lastDuoMessage { content } } }
              GRAPHQL
            end

            it 'reads each checkpoint up to its own place in the chain', :aggregate_failures do
              session = create_incremental_session('a')

              post_graphql(query, current_user: current_user)

              node = graphql_data.dig('duoWorkflowWorkflows', 'nodes')
                .find { |n| n['id'] == session.to_global_id.to_s }
              expect(node.dig('firstCheckpoint', 'lastDuoMessage', 'content')).to eq('a question')
              expect(node.dig('latestCheckpoint', 'lastDuoMessage', 'content')).to eq('a answer')
            end
          end
        end

        context 'when every row selects latestCheckpoint { latestTodoDuoMessage }' do
          let(:fields) { 'nodes { id latestCheckpoint { latestTodoDuoMessage { content } } }' }

          # Adds a checkpoint whose delta holds a todo_write followed by another message.
          def add_todo_checkpoint(workflow, name)
            create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: "#{name}-ts-3",
              parent_ts: "#{name}-ts-2")
            messages = [
              { 'content' => "#{name} plan", 'message_type' => 'tool',
                'tool_info' => { 'name' => 'todo_write', 'args' => { 'todos' => [{ 'content' => 'step' }] } } },
              { 'content' => "#{name} after plan", 'message_type' => 'agent' }
            ]
            create(:duo_workflows_checkpoint_blob, workflow: workflow, thread_ts: "#{name}-ts-3",
              channel: 'ui_chat_log', version: '3', step_action: 'conversation',
              data: Zlib::Deflate.deflate(Gitlab::Json.dump(messages)))
          end

          def returned_todo_messages
            graphql_data.dig('duoWorkflowWorkflows', 'nodes').to_h do |node|
              [node['id'], node.dig('latestCheckpoint', 'latestTodoDuoMessage', 'content')]
            end
          end

          it 'reads the newest todo message per row with a constant number of checkpoint queries',
            :aggregate_failures do
            sessions = %w[a b c].index_with { |name| create_incremental_session(name) }
            sessions.first(2).each { |name, workflow| add_todo_checkpoint(workflow, name) }
            post_graphql(query, current_user: current_user) # warm up per-request caches

            recorder = ActiveRecord::QueryRecorder.new do
              post_graphql(query, current_user: current_user)
            end

            # The same page-level queries as duoMessages, however many rows are on the page.
            expect(recorder.log.grep(/p_duo_workflows_checkpoint_headers/).size).to eq(2)
            expect(recorder.log.grep(/p_duo_workflows_checkpoint_blobs/).size).to eq(2)
            expect(returned_todo_messages).to eq(
              sessions['a'].to_global_id.to_s => 'a plan',
              sessions['b'].to_global_id.to_s => 'b plan',
              sessions['c'].to_global_id.to_s => nil
            )
          end

          context 'when a row also selects duoMessages' do
            let(:fields) do
              'nodes { id latestCheckpoint { duoMessages { content } latestTodoDuoMessage { content } } }'
            end

            it 'folds each chat log once for both fields when duoMessages is uncapped', :aggregate_failures do
              stub_feature_flags(duo_workflow_cap_duo_messages: false)
              session = create_incremental_session('a')
              add_todo_checkpoint(session, 'a')
              post_graphql(query, current_user: current_user) # warm up per-request caches

              recorder = ActiveRecord::QueryRecorder.new do
                post_graphql(query, current_user: current_user)
              end

              # The same queries as selecting either field alone.
              expect(recorder.log.grep(/p_duo_workflows_checkpoint_headers/).size).to eq(2)
              expect(recorder.log.grep(/p_duo_workflows_checkpoint_blobs/).size).to eq(2)
              checkpoint = graphql_data.dig('duoWorkflowWorkflows', 'nodes', 0, 'latestCheckpoint')
              expect(checkpoint['duoMessages'].pluck('content'))
                .to eq(['a question', 'a answer', 'a plan', 'a after plan'])
              expect(checkpoint.dig('latestTodoDuoMessage', 'content')).to eq('a plan')
            end

            it 'finds a todo that the duoMessages cap leaves out', :aggregate_failures do
              stub_const('Types::Ai::DuoWorkflows::WorkflowEventType::DUO_MESSAGES_CAP', 1)
              session = create_incremental_session('a')
              add_todo_checkpoint(session, 'a')

              post_graphql(query, current_user: current_user)

              checkpoint = graphql_data.dig('duoWorkflowWorkflows', 'nodes', 0, 'latestCheckpoint')
              expect(checkpoint['duoMessages'].pluck('content')).to eq(['a after plan'])
              expect(checkpoint.dig('latestTodoDuoMessage', 'content')).to eq('a plan')
            end
          end
        end

        context 'with a checkpoint_ns argument alongside the default lineage' do
          let(:fields) do
            'nodes { id latestCheckpoint { threadTs } subagent: latestCheckpoint(checkpointNs: "sub") { threadTs } }'
          end

          it 'serves each lineage its own newest header', :aggregate_failures do
            session = create_incremental_session('a')
            create(:duo_workflows_checkpoint_header, workflow: session, thread_ts: 'sub-ts-1',
              parent_ts: nil, checkpoint_ns: 'sub')

            post_graphql(query, current_user: current_user)

            expect(graphql_errors).to be_nil
            node = graphql_data.dig('duoWorkflowWorkflows', 'nodes').first
            expect(node.dig('latestCheckpoint', 'threadTs')).to eq('a-ts-2')
            expect(node.dig('subagent', 'threadTs')).to eq('sub-ts-1')
          end
        end
      end

      context 'with the ids argument' do
        let(:requested_workflow_a) { workflow_with_ide_environment }
        let(:requested_workflow_b) { workflow_with_web_environment }

        let(:variables) do
          { ids: [requested_workflow_a.to_global_id.to_s, requested_workflow_b.to_global_id.to_s] }
        end

        it 'returns only workflows whose ids were supplied', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil
          expect(returned_workflows.pluck('id')).to match_array(
            [requested_workflow_a.to_global_id.to_s, requested_workflow_b.to_global_id.to_s]
          )
        end

        context 'with a single id' do
          let(:variables) { { ids: [requested_workflow_a.to_global_id.to_s] } }

          it 'returns the matching workflow', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(returned_workflows.pluck('id')).to match_array([requested_workflow_a.to_global_id.to_s])
          end
        end

        context 'when ids is an empty array' do
          let(:variables) { { ids: [] } }

          it 'returns an empty connection without falling back to all workflows', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil
            expect(returned_workflows).to be_empty
          end
        end

        context 'when ids references a workflow the current user cannot read' do
          let(:variables) do
            { ids: [requested_workflow_a.to_global_id.to_s, remote_execution_workflow_another_user.to_global_id.to_s] }
          end

          it 'filters out the unauthorized workflow', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(returned_workflows.pluck('id')).to match_array([requested_workflow_a.to_global_id.to_s])
          end
        end

        context 'when querying the user permissions' do
          it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
            :read_duo_workflow do
            let(:boundary_object) { :user }
            let(:variables) { { ids: [requested_workflow_a.to_global_id.to_s] } }
            let(:query) do
              graphql_query_for('duoWorkflowWorkflows', variables, 'nodes { userPermissions { readDuoWorkflow } }')
            end

            let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
            let(:skipped_data_path) { [:duo_workflow_workflows, :nodes, 0, :user_permissions] }
          end
        end
      end

      context 'with the statuses argument' do
        let_it_be(:input_required_workflow, freeze: false) do
          create(:duo_workflows_workflow, :input_required, project: project, user: user)
        end

        let_it_be(:plan_approval_workflow, freeze: false) do
          create(:duo_workflows_workflow, :plan_approval_required, project: project, user: user)
        end

        let_it_be(:tool_call_approval_workflow, freeze: false) do
          create(:duo_workflows_workflow, :tool_call_approval_required, project: project, user: user)
        end

        let(:variables) { { statuses: [:PLAN_APPROVAL_REQUIRED, :TOOL_CALL_APPROVAL_REQUIRED] } }

        it 'returns only the sessions parked on an approval', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil
          expect(returned_workflows.pluck('id')).to match_array(
            [plan_approval_workflow.to_global_id.to_s, tool_call_approval_workflow.to_global_id.to_s]
          )
        end

        context 'when statuses is an empty array' do
          let(:variables) { { statuses: [] } }

          it 'returns an empty connection without falling back to all workflows', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil
            expect(returned_workflows).to be_empty
          end
        end

        context 'when combined with statusGroup' do
          let(:variables) { { status_group: :AWAITING_INPUT, statuses: [:PLAN_APPROVAL_REQUIRED] } }

          it 'rejects the query instead of intersecting the two filters' do
            post_graphql(query, current_user: current_user)

            expect(graphql_errors).to include(
              a_hash_including('message' => /Only one of \[statusGroup, statuses\] arguments is allowed/)
            )
          end
        end
      end

      context 'with toolCallApproved field' do
        let(:specific_workflow) { workflow_without_environment }
        let(:variables) { { workflow_id: specific_workflow.to_global_id.to_s } }
        let(:tool_name) { 'run_command' }
        let(:tool_call_args) { '{"command":"ls"}' }
        let(:query) do
          <<~GQL
            query {
              duoWorkflowWorkflows(workflowId: "#{specific_workflow.to_global_id}") {
                nodes {
                  id
                  toolCallApproved(toolName: "#{tool_name}", toolCallArgs: #{tool_call_args.to_json})
                }
              }
            }
          GQL
        end

        # The shared record keeps in-memory approvals after rollback, so a later update! of the
        # same value would write nothing.
        before do
          specific_workflow.reload
        end

        it 'returns false when no approvals exist' do
          post_graphql(query, current_user: current_user)

          expect(returned_workflows.first['toolCallApproved']).to be false
        end

        it 'returns true for exact match approval' do
          approvals = Ai::DuoWorkflows::Workflow::ToolCallApprovals.new
          approvals.add_approval(tool_name: 'run_command', call_args: tool_call_args)
          specific_workflow.update!(tool_call_approvals: approvals.to_h)

          post_graphql(query, current_user: current_user)

          expect(returned_workflows.first['toolCallApproved']).to be true
        end

        context 'when the approved args were serialized differently' do
          let(:tool_call_args) { '{"args":"diff -- caf\u00e9.txt","program":"git","timeout":30.0}' }

          it 'returns true' do
            approvals = Ai::DuoWorkflows::Workflow::ToolCallApprovals.new
            approvals.add_approval(
              tool_name: 'run_command', call_args: '{"program":"git","args":"diff -- café.txt","timeout":30}'
            )
            specific_workflow.update!(tool_call_approvals: approvals.to_h)

            post_graphql(query, current_user: current_user)

            expect(returned_workflows.first['toolCallApproved']).to be true
          end
        end

        it 'returns true for pattern match approval' do
          git_args = '{"command":"git status"}'
          git_query = <<~GQL
            query {
              duoWorkflowWorkflows(workflowId: "#{specific_workflow.to_global_id}") {
                nodes {
                  id
                  toolCallApproved(toolName: "run_command", toolCallArgs: #{git_args.to_json})
                }
              }
            }
          GQL

          approvals = Ai::DuoWorkflows::Workflow::ToolCallApprovals.new
          approvals.add_pattern_approval(tool_name: 'run_command', pattern: 'git *')
          specific_workflow.update!(tool_call_approvals: approvals.to_h)

          post_graphql(git_query, current_user: current_user)

          expect(returned_workflows.first['toolCallApproved']).to be true
        end

        it 'returns false for non-matching tool' do
          approvals = Ai::DuoWorkflows::Workflow::ToolCallApprovals.new
          approvals.add_approval(tool_name: 'read_file', call_args: '{"path": "/tmp"}')
          specific_workflow.update!(tool_call_approvals: approvals.to_h)

          post_graphql(query, current_user: current_user)

          expect(returned_workflows.first['toolCallApproved']).to be false
        end

        it 'returns false when tool_call_approvals is empty' do
          specific_workflow.update!(tool_call_approvals: {})

          post_graphql(query, current_user: current_user)

          expect(returned_workflows.first['toolCallApproved']).to be false
        end

        context 'when an admin rule sets the tool to Ask or Deny' do
          where(:access) { [:ask, :deny] }

          with_them do
            before do
              create(:ai_tool_rule, namespace: group, tool_name: tool_name, web_access: access, local_access: access)
              approvals = Ai::DuoWorkflows::Workflow::ToolCallApprovals.new
              approvals.add_approval(tool_name: tool_name, call_args: tool_call_args)
              # A fresh record, so the shared one keeps no in-memory approvals after rollback.
              Ai::DuoWorkflows::Workflow.find(specific_workflow.id).update!(tool_call_approvals: approvals.to_h)
            end

            it 'ignores the saved approval' do
              post_graphql(query, current_user: current_user)

              expect(returned_workflows.first['toolCallApproved']).to be false
            end
          end
        end

        context 'with admin rules and saved approvals' do
          def save_approvals(workflow)
            approvals = Ai::DuoWorkflows::Workflow::ToolCallApprovals.new
            yield approvals
            # A fresh record, so the shared one keeps no in-memory approvals after rollback.
            Ai::DuoWorkflows::Workflow.find(workflow.id).update!(tool_call_approvals: approvals.to_h)
          end

          def tool_call_approved?(workflow, tool_name, args)
            query = <<~GQL
              query {
                duoWorkflowWorkflows(workflowId: "#{workflow.to_global_id}") {
                  nodes { toolCallApproved(toolName: "#{tool_name}", toolCallArgs: #{args.to_json}) }
                }
              }
            GQL
            post_graphql(query, current_user: current_user)
            returned_workflows.first['toolCallApproved']
          end

          it 'ignores a saved pattern approval for an Ask tool' do
            create(:ai_tool_rule, namespace: group, tool_name: 'run_command', web_access: :ask, local_access: :ask)
            save_approvals(specific_workflow) { |a| a.add_pattern_approval(tool_name: 'run_command', pattern: 'git *') }

            expect(tool_call_approved?(specific_workflow, 'run_command', '{"command":"git status"}')).to be false
          end

          it 'keeps a saved approval for a tool without an Ask or Deny rule' do
            create(:ai_tool_rule, namespace: group, tool_name: 'read_file', web_access: :ask, local_access: :ask)
            save_approvals(specific_workflow) do |a|
              a.add_approval(tool_name: 'run_command', call_args: tool_call_args)
            end

            expect(tool_call_approved?(specific_workflow, 'run_command', tool_call_args)).to be true
          end

          it 'ignores a saved approval under the GitLab MCP spelling of an Ask tool' do
            create(:ai_tool_rule, namespace: group, tool_name: 'create_merge_request', web_access: :ask,
              local_access: :ask)
            args = '{"title":"x"}'
            save_approvals(specific_workflow) do |a|
              a.add_approval(tool_name: 'gitlab_save_merge_request', call_args: args)
            end

            expect(tool_call_approved?(specific_workflow, 'gitlab_save_merge_request', args)).to be false
          end

          context 'when the workflow runs in the IDE' do
            before do
              create(:ai_tool_rule, namespace: group, tool_name: 'run_command', web_access: nil, local_access: :ask)
              save_approvals(workflow_with_ide_environment) do |a|
                a.add_approval(tool_name: 'run_command', call_args: tool_call_args)
              end
            end

            it 'applies the local rule' do
              expect(tool_call_approved?(workflow_with_ide_environment, 'run_command', tool_call_args)).to be false
            end

            context 'when local tool governance is off' do
              before do
                stub_feature_flags(duo_workflow_local_tool_governance: false)
              end

              it 'keeps the saved approval' do
                expect(tool_call_approved?(workflow_with_ide_environment, 'run_command', tool_call_args)).to be true
              end
            end
          end
        end
      end

      context 'with toolCallApprovalMatch field' do
        let(:specific_workflow) { workflow_without_environment }
        let(:tool_name) { 'run_command' }
        let(:tool_call_args) { '{"command":"ls"}' }
        let(:query) do
          <<~GQL
            query {
              duoWorkflowWorkflows(workflowId: "#{specific_workflow.to_global_id}") {
                nodes {
                  id
                  toolCallApprovalMatch(toolName: "#{tool_name}", toolCallArgs: #{tool_call_args.to_json}) {
                    matched
                    matchType
                    matchedPattern
                  }
                }
              }
            }
          GQL
        end

        # The shared record keeps in-memory approvals after rollback, so a later update! of the
        # same value would write nothing.
        before do
          specific_workflow.reload
        end

        it 'returns unmatched when no approvals exist' do
          post_graphql(query, current_user: current_user)

          match = returned_workflows.first['toolCallApprovalMatch']
          expect(match).to eq('matched' => false, 'matchType' => nil, 'matchedPattern' => nil)
        end

        it 'returns EXACT_HASH for an exact match approval' do
          approvals = Ai::DuoWorkflows::Workflow::ToolCallApprovals.new
          approvals.add_approval(tool_name: 'run_command', call_args: tool_call_args)
          specific_workflow.update!(tool_call_approvals: approvals.to_h)

          post_graphql(query, current_user: current_user)

          match = returned_workflows.first['toolCallApprovalMatch']
          expect(match).to eq('matched' => true, 'matchType' => 'EXACT_HASH', 'matchedPattern' => nil)
        end

        it 'returns PATTERN and the winning pattern for a pattern match approval' do
          git_args = '{"command":"git status"}'
          git_query = <<~GQL
            query {
              duoWorkflowWorkflows(workflowId: "#{specific_workflow.to_global_id}") {
                nodes {
                  id
                  toolCallApprovalMatch(toolName: "run_command", toolCallArgs: #{git_args.to_json}) {
                    matched
                    matchType
                    matchedPattern
                  }
                }
              }
            }
          GQL

          approvals = Ai::DuoWorkflows::Workflow::ToolCallApprovals.new
          approvals.add_pattern_approval(tool_name: 'run_command', pattern: 'git *')
          specific_workflow.update!(tool_call_approvals: approvals.to_h)

          post_graphql(git_query, current_user: current_user)

          match = returned_workflows.first['toolCallApprovalMatch']
          expect(match).to eq('matched' => true, 'matchType' => 'PATTERN', 'matchedPattern' => 'git *')
        end

        it 'returns unmatched for a non-matching tool' do
          approvals = Ai::DuoWorkflows::Workflow::ToolCallApprovals.new
          approvals.add_approval(tool_name: 'read_file', call_args: '{"path": "/tmp"}')
          specific_workflow.update!(tool_call_approvals: approvals.to_h)

          post_graphql(query, current_user: current_user)

          match = returned_workflows.first['toolCallApprovalMatch']
          expect(match).to eq('matched' => false, 'matchType' => nil, 'matchedPattern' => nil)
        end

        it 'returns unmatched when an admin rule sets the tool to Deny' do
          create(:ai_tool_rule, namespace: group, tool_name: tool_name, web_access: :deny, local_access: :deny)
          approvals = Ai::DuoWorkflows::Workflow::ToolCallApprovals.new
          approvals.add_approval(tool_name: tool_name, call_args: tool_call_args)
          Ai::DuoWorkflows::Workflow.find(specific_workflow.id).update!(tool_call_approvals: approvals.to_h)

          post_graphql(query, current_user: current_user)

          match = returned_workflows.first['toolCallApprovalMatch']
          expect(match).to eq('matched' => false, 'matchType' => nil, 'matchedPattern' => nil)
        end

        it 'returns unmatched when an admin rule sets the tool to Ask' do
          create(:ai_tool_rule, namespace: group, tool_name: tool_name, web_access: :ask, local_access: :ask)
          approvals = Ai::DuoWorkflows::Workflow::ToolCallApprovals.new
          approvals.add_approval(tool_name: tool_name, call_args: tool_call_args)
          Ai::DuoWorkflows::Workflow.find(specific_workflow.id).update!(tool_call_approvals: approvals.to_h)

          post_graphql(query, current_user: current_user)

          match = returned_workflows.first['toolCallApprovalMatch']
          expect(match).to eq('matched' => false, 'matchType' => nil, 'matchedPattern' => nil)
        end

        context 'with a granular token' do
          before do
            approvals = Ai::DuoWorkflows::Workflow::ToolCallApprovals.new
            approvals.add_approval(tool_name: tool_name, call_args: tool_call_args)
            specific_workflow.update!(tool_call_approvals: approvals.to_h)
          end

          it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
            :read_duo_workflow do
            let(:boundary_object) { :user }
            let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
            let(:skipped_data_path) { [:duo_workflow_workflows, :nodes, 0, :tool_call_approval_match, :match_type] }
          end
        end
      end

      context 'with the sort argument' do
        context 'when CREATED_ASC' do
          let(:variables) { { sort: :CREATED_ASC } }

          it 'returns the workflows oldest first', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil

            expect(returned_workflows.length).to eq(all_project_workflows.length + all_namespace_workflows.length)
            expect(returned_workflows.first['createdAt']).to be < returned_workflows.last['createdAt']
          end
        end

        context 'when CREATED_DESC' do
          let(:variables) { { sort: :CREATED_DESC } }

          it 'returns the workflows latest first', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil

            expect(returned_workflows.length).to eq(all_project_workflows.length + all_namespace_workflows.length)
            expect(returned_workflows.first['createdAt']).to be > returned_workflows.last['createdAt']
          end
        end

        context 'when STATUS_ASC' do
          let(:variables) { { sort: :STATUS_ASC } }

          it 'returns the workflows ordered by status ascending', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil

            statuses = returned_workflows.pluck('status')
            expect(statuses).to eq(%w[
              CREATED CREATED CREATED
              CREATED CREATED CREATED
              CREATED RUNNING RUNNING
            ])
          end
        end

        context 'when STATUS_DESC' do
          let(:variables) { { sort: :STATUS_DESC } }

          it 'returns the workflows ordered by status descending', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil

            statuses = returned_workflows.pluck('status')
            expect(statuses).to eq(%w[
              RUNNING RUNNING CREATED
              CREATED CREATED CREATED
              CREATED CREATED CREATED
            ])
          end
        end
      end

      context 'with the type argument' do
        let(:variables) { { type: 'software_development' } }

        it 'returns only workflows with the specified type', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil

          expect(returned_workflows).not_to be_empty

          returned_workflows.each do |returned_workflow|
            expect(returned_workflow['workflowDefinition']).to eq('software_development')
          end
        end
      end

      context 'with the search argument' do
        let(:variables) { { search: 'soft devel' } }

        it 'returns only workflows matching the search criteria', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil

          expect(returned_workflows).not_to be_empty

          returned_workflows.each do |returned_workflow|
            expect(returned_workflow['workflowDefinition']).to eq('software_development')
          end
        end
      end

      context 'with the search argument containing possible IDs' do
        let(:variables) do
          { search: "soft devel #{workflow_with_web_environment.id} ##{archived_workflow.id}" }
        end

        # The archived workflow is older than the guard's 30-day search window.
        it 'returns only matching workflows created inside the search window', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil
          expect(returned_workflows.pluck('id')).to eq([workflow_with_web_environment.to_global_id.to_s])
        end

        context 'when the search only has IDs' do
          let(:variables) { { search: "##{archived_workflow.id}" } }

          it 'still finds a workflow older than the search window' do
            post_graphql(query, current_user: current_user)

            expect(returned_workflows.pluck('id')).to eq([archived_workflow.to_global_id.to_s])
          end
        end
      end

      context 'with the search argument scoped to a project' do
        let(:variables) { { search: 'soft devel', project_path: project.full_path } }

        it 'returns matching workflows without error', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil
          expect(returned_workflows).not_to be_empty
        end

        it 'tracks a search_duo_workflow_sessions internal event' do
          expect { post_graphql(query, current_user: current_user) }
            .to trigger_internal_events('search_duo_workflow_sessions')
            .with(user: current_user, project: project, namespace: project.namespace,
              category: Resolvers::Ai::DuoWorkflows::WorkflowsResolver.name,
              additional_properties: { label: 'project', value: 2 })
        end

        it 'logs a structured search entry' do
          expect(Gitlab::AppLogger).to receive(:info).with(
            hash_including(
              message: 'duo_workflow_session_search',
              Labkit::Fields::GL_USER_ID => current_user.id,
              Labkit::Fields::GL_PROJECT_ID => project.id,
              scope: 'project',
              word_count: 2,
              char_count: 10
            )
          )

          post_graphql(query, current_user: current_user)
        end

        context 'when the user has exceeded the project search rate limit' do
          before do
            allow(::Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
            allow(::Gitlab::ApplicationRateLimiter).to receive(:throttled?)
              .with(:duo_workflow_project_search, scope: { user: current_user, project: project })
              .and_return(true)
          end

          it 'returns a too many requests error', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).not_to be_nil
            expect(graphql_errors.first['message']).to include('Too many search requests')
          end
        end

        context 'when the search is scoped by project ID' do
          let(:variables) { { search: 'soft devel', project_id: project.to_global_id.to_s } }

          it 'logs the search as project-scoped' do
            expect(Gitlab::AppLogger).to receive(:info).with(
              hash_including(scope: 'project', Labkit::Fields::GL_PROJECT_ID => project.id)
            )

            post_graphql(query, current_user: current_user)
          end
        end

        it 'looks up the project once' do
          expect(::Project).to receive(:find_by_full_path).with(project.full_path).once.and_call_original

          post_graphql(query, current_user: current_user)
        end

        context 'when the user cannot use Duo workflows in the project' do
          let_it_be(:inaccessible_project) { create(:project, :private) }

          let(:variables) { { search: 'soft devel', project_path: inaccessible_project.full_path } }

          it 'neither tracks nor logs the search', :aggregate_failures do
            expect(Gitlab::AppLogger).not_to receive(:info).with(hash_including(message: 'duo_workflow_session_search'))

            expect { post_graphql(query, current_user: current_user) }
              .not_to trigger_internal_events('search_duo_workflow_sessions')
            expect(returned_workflows).to be_empty
          end
        end

        context 'when the search runs through the project field' do
          let(:query) do
            graphql_query_for('project', { full_path: project.full_path },
              "duoWorkflowWorkflows(search: \"soft devel\") { nodes { id } }")
          end

          it 'logs the search as project-scoped' do
            expect(Gitlab::AppLogger).to receive(:info).with(
              hash_including(scope: 'project', Labkit::Fields::GL_PROJECT_ID => project.id)
            )

            post_graphql(query, current_user: current_user)
          end
        end
      end

      context 'with the status_group argument' do
        let(:variables) { { statusGroup: :ACTIVE } }

        it 'returns only workflows with in that status group', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil

          expect(returned_workflows).not_to be_empty

          returned_workflows.each do |returned_workflow|
            expect(returned_workflow['statusGroup']).to eq('ACTIVE')
          end
        end
      end

      context 'with the exclude_types argument' do
        let(:variables) { { exclude_types: %w[chat] } }

        it 'excludes workflows with the specified types', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil

          expect(returned_workflows).not_to be_empty

          returned_workflows.each do |returned_workflow|
            expect(returned_workflow['workflowDefinition']).not_to eq('chat')
          end
        end
      end

      context 'with multiple exclude_types' do
        let(:variables) { { exclude_types: %w[chat convert_to_gitlab_ci] } }

        it 'excludes workflows with any of the specified types', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil

          expect(returned_workflows).not_to be_empty

          returned_workflows.each do |returned_workflow|
            expect(returned_workflow['workflowDefinition']).not_to be_in(%w[chat convert_to_gitlab_ci])
          end
        end
      end

      context 'with both type and exclude_types arguments' do
        context 'when type and exclude_types are different' do
          let(:variables) { { type: 'software_development', exclude_types: %w[chat] } }

          it 'applies both filters correctly', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil

            expect(returned_workflows).not_to be_empty

            returned_workflows.each do |returned_workflow|
              expect(returned_workflow['workflowDefinition']).to eq('software_development')
              expect(returned_workflow['workflowDefinition']).not_to eq('chat')
            end
          end
        end

        context 'when type matches one of exclude_types' do
          let(:variables) { { type: 'software_development', exclude_types: %w[chat software_development] } }

          it 'returns an empty array', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil
            expect(returned_workflows).to be_empty
          end
        end

        context 'when type is different from all exclude_types' do
          let(:variables) { { type: 'software_development', exclude_types: %w[chat convert_to_gitlab_ci] } }

          it 'applies all filters correctly', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil

            expect(returned_workflows).not_to be_empty

            returned_workflows.each do |returned_workflow|
              expect(returned_workflow['workflowDefinition']).to eq('software_development')
              expect(returned_workflow['workflowDefinition']).not_to be_in(%w[chat convert_to_gitlab_ci])
            end
          end
        end
      end

      context 'with archived and stalled fields' do
        it 'returns the correct archived and stalled values', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil

          returned_workflows_by_id = returned_workflows.index_by { |w| w['id'] }

          # Check archived workflow
          archived_result = returned_workflows_by_id[archived_workflow.to_global_id.to_s]
          expect(archived_result).not_to be_nil
          expect(archived_result['archived']).to be(true)
          expect(archived_result['stalled']).to be(false) # archived workflows in created state are not stalled

          # Check stalled workflow (running state with no checkpoints)
          stalled_result = returned_workflows_by_id[stalled_workflow.to_global_id.to_s]
          expect(stalled_result).not_to be_nil
          expect(stalled_result['archived']).to be(false)
          expect(stalled_result['stalled']).to be(true)

          # Check non-stalled workflow with checkpoint
          non_stalled_result = returned_workflows_by_id[non_stalled_workflow_with_checkpoint.to_global_id.to_s]
          expect(non_stalled_result).not_to be_nil
          expect(non_stalled_result['archived']).to be(false)
          expect(non_stalled_result['stalled']).to be(false)

          # Check regular workflows (not archived, in created state so not stalled)
          [workflow_without_environment, workflow_with_ide_environment,
            workflow_with_web_environment].each do |workflow|
            result = returned_workflows_by_id[workflow.to_global_id.to_s]
            expect(result).not_to be_nil
            expect(result['archived']).to be(false)
            expect(result['stalled']).to be(false)
          end
        end
      end

      context 'with the workflow_id argument for archived workflow' do
        let(:variables) { { workflow_id: archived_workflow.to_global_id.to_s } }

        it 'returns the archived workflow with correct archived status', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil

          expect(returned_workflows.length).to eq(1)
          expect(returned_workflows.first['id']).to eq(archived_workflow.to_global_id.to_s)
          expect(returned_workflows.first['archived']).to be(true)
          expect(returned_workflows.first['stalled']).to be(false)
        end
      end

      context 'with the workflow_id argument for stalled workflow' do
        let(:variables) { { workflow_id: stalled_workflow.to_global_id.to_s } }

        it 'returns the stalled workflow with correct stalled status', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil

          expect(returned_workflows.length).to eq(1)
          expect(returned_workflows.first['id']).to eq(stalled_workflow.to_global_id.to_s)
          expect(returned_workflows.first['archived']).to be(false)
          expect(returned_workflows.first['stalled']).to be(true)
        end
      end

      context 'when offset pagination is needed' do
        let(:page_info) { graphql_data.dig('duoWorkflowWorkflows', 'pageInfo') }
        let(:variables) { { sort: :STATUS_DESC, first: 3, after: GraphQL::Schema::Base64Encoder.encode('3') } }

        it 'returns the workflows ordered by status descending', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(returned_workflows.length).to eq(3)
          expect(returned_workflows.pluck('status')).to eq(%w[CREATED CREATED CREATED])
          expect(page_info['hasNextPage']).to be(true)
          expect(page_info['hasPreviousPage']).to be(true)
        end
      end

      it 'serves the page when one of the sessions lives in a personal project', :aggregate_failures do
        create(:duo_workflows_workflow, :agentic_chat, project: create(:project, :in_user_namespace), user: user)
        id_query = graphql_query_for('duoWorkflowWorkflows', {}, 'nodes { id }')

        post_graphql(id_query, current_user: current_user)

        expect(response).to have_gitlab_http_status(:success)
        expect(graphql_errors).to be_nil
        expect(returned_workflows).not_to be_empty
      end

      it 'does not have N+1 queries when adding more workflows', :request_store do
        # Minimal fields to keep the query focused on the N+1 from authorization
        n1_fields = <<~GRAPHQL
          nodes { id goal workflowDefinition status allowClientInjectedMcpTools }
        GRAPHQL
        n1_query = graphql_query_for('duoWorkflowWorkflows', {}, n1_fields)

        post_graphql(n1_query, current_user: current_user)

        control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
          post_graphql(n1_query, current_user: current_user)
        end

        create_list(:duo_workflows_workflow, 3, project: project, user: user)

        expect do
          post_graphql(n1_query, current_user: current_user)
        end.not_to exceed_query_limit(control).allow_skip_cache_inconsistency
      end

      it 'batch-loads checkpointWrites into a single query instead of one query per workflow' do
        workflows_with_writes = create_list(:duo_workflows_workflow, 3, project: project, user: user)
        workflows_with_writes.each do |workflow|
          checkpoint = create(:duo_workflows_checkpoint, workflow: workflow, project: project)
          create(:duo_workflows_checkpoint_write, workflow: workflow, thread_ts: checkpoint.thread_ts,
            project: project)
        end

        fields_with_writes = <<~GRAPHQL
          nodes { id firstCheckpoint { threadTs checkpointWrites { id } } }
        GRAPHQL
        n1_query = graphql_query_for('duoWorkflowWorkflows', {}, fields_with_writes)

        recorder = ActiveRecord::QueryRecorder.new(skip_cached: false) do
          post_graphql(n1_query, current_user: current_user)
        end

        checkpoint_write_queries = recorder.log.count { |sql| sql.include?('duo_workflows_checkpoint_writes') }

        expect(checkpoint_write_queries).to eq(1)
      end

      context 'with agentName field' do
        it 'returns agent names correctly', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil

          # Custom catalog agent - should return the catalog item name
          workflow_with_catalog_agent = returned_workflows.find do |w|
            w['aiCatalogItemVersionId'] == ai_catalog_item_version.to_global_id.to_s
          end
          expect(workflow_with_catalog_agent).not_to be_nil
          expect(workflow_with_catalog_agent['agentName']).to eq(ai_catalog_item_version.item.name)

          # Foundational agent - should return foundational agent name
          agentic_chat_workflow = returned_workflows.find do |w|
            w['id'] == namespace_level_workflow.to_global_id.to_s
          end
          expect(agentic_chat_workflow).not_to be_nil
          expect(agentic_chat_workflow['agentName']).to eq('GitLab Duo')

          # No agent info - should return nil
          workflows_without_agents = returned_workflows.select do |w|
            w['aiCatalogItemVersionId'].nil? && w['agentName'].nil?
          end
          expect(workflows_without_agents).not_to be_empty
        end
      end

      context 'with modelMetadataName and modelMetadataIdentifier fields' do
        let(:model_metadata) do
          Gitlab::Json.dump({ 'provider' => 'gitlab', 'name' => 'claude_sonnet_4_6',
                              'identifier' => 'claude-sonnet-4-20250514' })
        end

        let(:specific_workflow) { workflow_without_environment }
        let(:variables) { { workflow_id: specific_workflow.to_global_id.to_s } }

        context 'when model_metadata_json is set on the workflow' do
          before do
            specific_workflow.update!(model_metadata_json: model_metadata)
          end

          it 'returns the model name and identifier', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil

            returned_workflow = returned_workflows.first
            expect(returned_workflow['modelMetadataName']).to eq('claude_sonnet_4_6')
            expect(returned_workflow['modelMetadataIdentifier']).to eq('claude-sonnet-4-20250514')
          end
        end

        context 'when model_metadata_json is not set on the workflow' do
          before do
            specific_workflow.update_column(:model_metadata_json, nil)
          end

          it 'returns nil for model name and identifier', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil

            returned_workflow = returned_workflows.first
            expect(returned_workflow['modelMetadataName']).to be_nil
            expect(returned_workflow['modelMetadataIdentifier']).to be_nil
          end
        end
      end

      context 'with sourceType and sourceLink fields' do
        let(:specific_workflow) { workflow_without_environment }
        let(:variables) { { workflow_id: specific_workflow.to_global_id.to_s } }

        context 'when source_type and source_link are set on the workflow' do
          before do
            specific_workflow.update_columns(
              source_type: Ai::DuoWorkflows::Workflow.source_types[:slack],
              source_link: 'https://example.slack.com/archives/C123'
            )
          end

          it 'returns the source type and source link', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil

            returned_workflow = returned_workflows.first
            expect(returned_workflow['sourceType']).to eq('SLACK')
            expect(returned_workflow['sourceLink']).to eq('https://example.slack.com/archives/C123')
          end
        end

        context 'when source_type and source_link are not set on the workflow' do
          before do
            specific_workflow.update_columns(source_type: nil, source_link: nil)
          end

          it 'returns nil for source type and source link', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil

            returned_workflow = returned_workflows.first
            expect(returned_workflow['sourceType']).to be_nil
            expect(returned_workflow['sourceLink']).to be_nil
          end
        end
      end

      context 'with flowMetadataVersion, flowMetadataId, and flowMetadataSchemaVersion fields' do
        let(:flow_metadata) do
          Gitlab::Json.dump({ 'flow_version' => '2.0.0', 'schema_version' => 'v1', 'flow_id' => 'developer' })
        end

        let(:specific_workflow) { workflow_without_environment }
        let(:variables) { { workflow_id: specific_workflow.to_global_id.to_s } }

        context 'when flow_metadata_json is set on the workflow' do
          before do
            specific_workflow.update!(flow_metadata_json: flow_metadata)
          end

          it 'returns the flow version, id, and schema version', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil

            returned_workflow = returned_workflows.first
            expect(returned_workflow['flowMetadataVersion']).to eq('2.0.0')
            expect(returned_workflow['flowMetadataId']).to eq('developer')
            expect(returned_workflow['flowMetadataSchemaVersion']).to eq('v1')
          end
        end

        context 'when flow_metadata_json is not set on the workflow' do
          before do
            specific_workflow.update_column(:flow_metadata_json, nil)
          end

          it 'returns nil for flow metadata fields', :aggregate_failures do
            post_graphql(query, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors).to be_nil

            returned_workflow = returned_workflows.first
            expect(returned_workflow['flowMetadataVersion']).to be_nil
            expect(returned_workflow['flowMetadataId']).to be_nil
            expect(returned_workflow['flowMetadataSchemaVersion']).to be_nil
          end
        end
      end
    end

    context 'when duo_features_enabled settings vary across the namespace hierarchy' do
      let_it_be(:hierarchy_group, freeze: false) { create(:group) }
      let_it_be_with_reload(:hierarchy_user) { create(:user, developer_of: hierarchy_group) }

      let_it_be(:enabled_project, freeze: false) do
        create(:project, :public, group: hierarchy_group, creator: hierarchy_user,
          project_setting: build(:project_setting))
      end

      let_it_be(:disabled_project, freeze: false) do
        create(:project, :public, group: hierarchy_group, creator: hierarchy_user,
          project_setting: build(:project_setting))
      end

      let_it_be(:enabled_project_workflow, freeze: false) do
        create(:duo_workflows_workflow, project: enabled_project, user: hierarchy_user)
      end

      let_it_be(:disabled_project_workflow, freeze: false) do
        create(:duo_workflows_workflow, project: disabled_project, user: hierarchy_user)
      end

      let_it_be(:hierarchy_namespace_workflow, freeze: false) do
        create(:duo_workflows_workflow, :agentic_chat, namespace: hierarchy_group, user: hierarchy_user)
      end

      before do
        allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          allow(authorizer).to receive_messages(allowed_to_use?: true, allowed_to_use_for_resource?: true)
        end

        disabled_project.project_setting.reload.update!(duo_features_enabled: false)
        enabled_project.project_setting.reload.update!(duo_features_enabled: group_and_project_states[:project])
        hierarchy_group.namespace_settings.reload.update!(duo_features_enabled: group_and_project_states[:group])
      end

      def returned_workflow_ids
        post_graphql(query, current_user: hierarchy_user)
        returned_workflows.pluck('id')
      end

      context 'when Duo features are disabled everywhere in the hierarchy' do
        let(:group_and_project_states) { { group: false, project: false } }

        it 'returns no workflows from any resource in the hierarchy' do
          expect(returned_workflow_ids).to be_empty
        end
      end

      context 'when Duo features are disabled on the group but enabled on a descendant project' do
        let(:group_and_project_states) { { group: false, project: true } }

        it 'returns only the Duo-enabled project workflow, not the group-level or Duo-disabled workflows, ' \
          'for the current user', :aggregate_failures do
          ids = returned_workflow_ids

          expect(ids).to include(enabled_project_workflow.to_global_id.to_s)
          expect(ids).not_to include(disabled_project_workflow.to_global_id.to_s)
          expect(ids).not_to include(hierarchy_namespace_workflow.to_global_id.to_s)
          expect(returned_workflows.pluck('userId').uniq).to contain_exactly(hierarchy_user.to_global_id.to_s)
        end
      end

      context 'when Duo features are enabled on both the group and a descendant project' do
        let(:group_and_project_states) { { group: true, project: true } }

        it 'returns the Duo-enabled and namespace workflows, but not the Duo-disabled project', :aggregate_failures do
          ids = returned_workflow_ids

          expect(ids).to include(enabled_project_workflow.to_global_id.to_s)
          expect(ids).not_to include(disabled_project_workflow.to_global_id.to_s)
          expect(ids).to include(hierarchy_namespace_workflow.to_global_id.to_s)
        end
      end
    end
  end
end
# rubocop:enable RSpec/MultipleMemoizedHelpers
