# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::DuoWorkflows::ListDuoAgentsAndFlowsTool, feature_category: :mcp_server do
  include Ai::Catalog::TestHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be(:organization, freeze: false) { create(:organization) }
  let_it_be(:group, freeze: false) { create(:group) }
  let_it_be(:user, freeze: false) { create(:user, developer_of: group) }
  let_it_be(:project, freeze: false) { create(:project, group: group) }
  let_it_be(:other_project, freeze: false) { create(:project, group: group) }

  let(:params) { { project_id: project.full_path } }
  let(:tool) { described_class.new(current_user: user, params: params, access_token: nil) }

  before do
    enable_ai_catalog
    allow(::Organizations::Organization).to receive(:default_organization).and_return(organization)
  end

  describe 'versioning' do
    it 'queries the configured catalog items connection' do
      expect(tool.operation_name).to eq('aiCatalogConfiguredItems')
    end
  end

  describe '#governed_containers' do
    it 'governs by the project named with project_id' do
      expect(tool.governed_containers).to contain_exactly(project)
    end
  end

  describe '#build_variables' do
    it 'resolves the project to a global ID and asks for both item types' do
      expect(tool.build_variables).to eq(
        projectId: project.to_global_id.to_s,
        itemTypes: %w[AGENT FLOW THIRD_PARTY_FLOW],
        includeChatAgents: true,
        includeTriggers: false,
        first: 20
      )
    end

    context 'with a numeric project ID' do
      let(:params) { { project_id: project.id.to_s } }

      it 'resolves the same project' do
        expect(tool.build_variables).to include(projectId: project.to_global_id.to_s)
      end
    end

    context 'with a project URL' do
      let(:params) { { url: "#{project.web_url}/-/automate/agent-sessions" } }

      it 'resolves the project from the URL' do
        expect(tool.build_variables).to include(projectId: project.to_global_id.to_s)
      end
    end

    context 'with both a URL and a project ID' do
      let(:params) { { url: project.web_url, project_id: project.full_path } }

      it 'asks for exactly one' do
        expect { tool.build_variables }.to raise_error(ArgumentError, 'Provide exactly one of: url or project_id')
      end
    end

    context 'with neither a URL nor a project ID' do
      let(:params) { {} }

      it 'asks for exactly one' do
        expect { tool.build_variables }.to raise_error(ArgumentError, 'Provide exactly one of: url or project_id')
      end
    end

    context 'with an item type filter and cursor' do
      let(:params) { { project_id: project.full_path, item_type: 'flow', first: 5, after: 'cursor-1' } }

      it 'uses the GraphQL enum name and cursor pagination variables' do
        expect(tool.build_variables).to eq(
          projectId: project.to_global_id.to_s,
          itemTypes: %w[FLOW],
          includeChatAgents: false,
          includeTriggers: false,
          first: 5,
          after: 'cursor-1'
        )
      end
    end

    context 'when triggers are asked for' do
      let(:params) { { project_id: project.full_path, include_triggers: true } }

      it 'selects them' do
        expect(tool.build_variables).to include(includeTriggers: true)
      end
    end

    context 'when the project is not visible to the user' do
      let(:params) { { project_id: create(:project).full_path } }

      it 'refuses to build a query for it' do
        expect { tool.build_variables }.to raise_error(StandardError, /not found or inaccessible/)
      end
    end
  end

  describe '#execute' do
    let_it_be(:flow_item, freeze: false) do
      create(:ai_catalog_flow, :with_released_version, project: project,
        name: 'Release notes', description: 'Writes release notes.')
    end

    let_it_be(:agent_item, freeze: false) do
      create(:ai_catalog_agent, project: project, name: 'Reviewer', description: 'Reviews merge requests.')
    end

    let_it_be(:flow_consumer, freeze: false) do
      create(:ai_catalog_item_consumer, :child_item_consumer, project: project, item: flow_item)
    end

    let_it_be(:agent_consumer, freeze: false) do
      create(:ai_catalog_item_consumer, project: project, item: agent_item)
    end

    it 'returns the enabled agents and flows, with a startable id only for flows' do
      result = tool.execute

      expect(result[:isError]).to be(false)
      expect(catalog_items(result)).to contain_exactly(
        {
          'name' => 'Release notes',
          'description' => 'Writes release notes.',
          'type' => 'flow',
          'foundational' => false,
          'workflow_definition' => nil,
          'can_start_session' => true,
          'ai_catalog_item_consumer_id' => flow_consumer.id
        },
        {
          'name' => 'Reviewer',
          'description' => 'Reviews merge requests.',
          'type' => 'agent',
          'foundational' => false,
          'workflow_definition' => nil,
          'can_start_session' => false,
          'ai_catalog_item_consumer_id' => nil
        }
      )
      expect(result.dig(:structuredContent, 'pageInfo')).to include('hasNextPage' => false)
      expect(result[:content]).to eq([{ type: 'text', text: Gitlab::Json.dump(result[:structuredContent]) }])
    end

    context 'with a flow enabled for all projects in the top-level group' do
      let_it_be(:inherited_flow, freeze: false) do
        create(:ai_catalog_flow, :public, :with_released_version, organization: group.organization,
          name: 'Inherited flow')
      end

      let_it_be(:inheritance_consumer, freeze: false) do
        create(:ai_catalog_item_consumer, :inheritance, group: group, item: inherited_flow)
      end

      where(:caller_role) { %i[group_developer project_developer] }

      with_them do
        let(:caller) { caller_role == :group_developer ? user : create(:user, developer_of: project) }

        it 'lists it as startable, with the id of the record on the group' do
          result = described_class.new(current_user: caller, params: params, access_token: nil).execute
          row = catalog_items(result).find { |item| item['name'] == 'Inherited flow' }

          expect(row).to include('can_start_session' => true, 'ai_catalog_item_consumer_id' => inheritance_consumer.id)
        end
      end
    end

    it 'withholds the id from a flow the user cannot execute' do
      unreleased = create(:ai_catalog_flow, project: project, name: 'Draft only')
      create(:ai_catalog_item_consumer, :child_item_consumer, project: project, item: unreleased)

      row = catalog_items(tool.execute).find { |item| item['name'] == 'Draft only' }

      expect(row).to include('can_start_session' => false, 'ai_catalog_item_consumer_id' => nil)
    end

    it 'lists external agents, which cannot be started either' do
      external = create(:ai_catalog_third_party_flow, project: project, name: 'External one')
      create(:ai_catalog_item_consumer, project: project, item: external)

      row = catalog_items(tool.execute).find { |item| item['name'] == 'External one' }

      expect(row).to include('type' => 'third_party_flow', 'can_start_session' => false,
        'ai_catalog_item_consumer_id' => nil)
    end

    it 'filters to a single item type' do
      result = execute_tool(item_type: 'flow')

      expect(item_names(result)).to contain_exactly('Release notes')
    end

    it 'omits items that are configured but disabled' do
      flow_consumer.update!(enabled: false)

      result = tool.execute

      expect(item_names(result)).to contain_exactly('Reviewer')
    end

    it 'omits items configured in another project' do
      create(:ai_catalog_item_consumer, project: other_project,
        item: create(:ai_catalog_agent, project: other_project, name: 'Elsewhere'))

      result = tool.execute

      expect(item_names(result)).not_to include('Elsewhere')
    end

    it 'truncates a long description' do
      flow_item.update!(description: 'a' * 300)

      result = tool.execute

      description = catalog_items(result).find { |item| item['type'] == 'flow' }['description']
      expect(description.length).to eq(described_class::DESCRIPTION_PREVIEW_LIMIT)
    end

    it 'paginates with the returned cursor' do
      first_page = execute_tool(first: 1)

      expect(catalog_items(first_page).size).to eq(1)
      expect(first_page.dig(:structuredContent, 'pageInfo', 'hasNextPage')).to be(true)

      second_page = execute_tool(first: 1, after: first_page.dig(:structuredContent, 'pageInfo', 'endCursor'))

      expect(item_names(second_page)).not_to eq(item_names(first_page))
    end

    context 'when triggers are asked for' do
      include_context 'with scheduled triggers available'

      let(:params) { { project_id: project.full_path, include_triggers: true } }
      let(:event_types) { ::Ai::FlowTrigger::EVENT_TYPES }
      let(:flow_row) { catalog_items(tool.execute).find { |item| item['name'] == 'Release notes' } }

      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(any_args).and_return(true)
        allow(user).to receive_messages(allowed_to_use?: true)
        allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          allow(authorizer).to receive(:allowed_to_use_for_resource?).and_return(true)
        end
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(true)
      end

      it 'returns the triggers of each flow, with their kind, state and last run', :aggregate_failures do
        mention = create_trigger(event_types: [event_types[:mention]])
        scheduled = create_trigger(:autonomous, active: false)
        create(:duo_workflows_workflow, :running, project: project, environment: :web,
          trigger_flow_trigger: mention, service_account: mention.service_account)

        triggers = flow_row['triggers'].index_by { |trigger| trigger['id'] }

        expect(flow_row).to include('enabled' => true, 'can_start_session' => true)
        expect(triggers[mention.id]).to include(
          'event_types' => ['mention'], 'kind' => 'event', 'active' => true,
          'last_run' => a_hash_including('status' => 'running', 'finished_at' => nil)
        )
        expect(triggers[scheduled.id]).to include(
          'event_types' => ['scheduled'], 'kind' => 'scheduled', 'active' => false, 'last_run' => nil
        )
      end

      it 'gives a security_policy trigger no kind, as the kind filter does' do
        # Only the system creates these triggers, so the fixture skips the target validations.
        policy_trigger = build(:ai_flow_trigger, :for_catalog_consumer, project: project,
          ai_catalog_item_consumer: flow_consumer, event_types: [event_types[:security_policy]])
          .tap { |trigger| trigger.save!(validate: false) }

        expect(flow_row['triggers'].find { |trigger| trigger['id'] == policy_trigger.id })
          .to include('event_types' => ['security_policy'], 'kind' => nil)
      end

      it 'returns an empty list for an item without triggers' do
        expect(catalog_items(tool.execute).find { |item| item['name'] == 'Reviewer' })
          .to include('enabled' => true, 'triggers' => [])
      end

      it 'keeps a disabled flow, which cannot be started', :aggregate_failures do
        create_trigger(event_types: [event_types[:mention]])
        flow_consumer.reload.update!(enabled: false)

        expect(flow_row).to include('enabled' => false, 'can_start_session' => false,
          'ai_catalog_item_consumer_id' => nil)
        expect(flow_row['triggers'].size).to eq(1)
      end

      it 'gives the foundational chat agents no triggers' do
        expect(chat_agent_items(tool.execute)).to all(include('enabled' => true, 'triggers' => []))
      end

      context 'with a flow inherited from the top-level group' do
        let_it_be(:inherited_trigger, freeze: false) do
          create(:ai_flow_trigger, :for_inheritance_consumer, group: group)
        end

        let(:inherited_name) { inherited_trigger.ai_catalog_item_consumer.item.name }

        def inherited_row(caller)
          result = described_class.new(current_user: caller, params: params, access_token: nil).execute
          catalog_items(result).find { |item| item['name'] == inherited_name }
        end

        it 'returns its triggers to a member of the group' do
          expect(inherited_row(user)['triggers']).to contain_exactly(a_hash_including('id' => inherited_trigger.id))
        end

        context 'when the caller is a member of the project only' do
          let_it_be(:project_member, freeze: false) { create(:user, developer_of: project) }

          before do
            allow(project_member).to receive_messages(allowed_to_use?: true)
            allow(Ability).to receive(:allowed?).with(project_member, :duo_workflow, project).and_return(true)
          end

          it 'returns its triggers, which are read through the project', :aggregate_failures do
            expect(Ability.allowed?(project_member, :read_ai_flow_trigger, group)).to be(false)
            expect(inherited_row(project_member)['triggers'])
              .to contain_exactly(a_hash_including('id' => inherited_trigger.id))
          end

          context 'when a granular token denied reading flow triggers' do
            before do
              allow(::Current).to receive(:granular_denied_permissions).and_return([:read_ai_flow_trigger])
            end

            it 'returns null triggers' do
              expect(inherited_row(project_member)).to include('triggers' => nil)
            end
          end
        end
      end

      context 'when the user cannot read flow triggers' do
        let_it_be(:reporter, freeze: false) { create(:user, reporter_of: group) }

        before do
          allow(reporter).to receive_messages(allowed_to_use?: true)
        end

        it 'returns null triggers rather than an empty list', :aggregate_failures do
          result = described_class.new(current_user: reporter, params: params, access_token: nil).execute
          row = catalog_items(result).find { |item| item['name'] == 'Reviewer' }

          expect(Ability.allowed?(reporter, :read_ai_flow_trigger, project)).to be(false)
          expect(row).to include('enabled' => true, 'triggers' => nil)
        end
      end

      context 'when a trigger has an event type the tool does not know' do
        before do
          allow(GitlabSchema).to receive(:execute).and_return(
            'data' => {
              'aiCatalogConfiguredItems' => {
                'pageInfo' => { 'hasNextPage' => false, 'endCursor' => nil },
                'nodes' => [
                  {
                    'id' => 'gid://gitlab/Ai::Catalog::ItemConsumer/41', 'enabled' => true,
                    'userPermissions' => { 'executeAiCatalogItem' => true },
                    'item' => {
                      'name' => 'A flow', 'description' => '', 'itemType' => 'FLOW', 'foundational' => false
                    },
                    'flowTriggers' => [
                      { 'id' => 'gid://gitlab/Ai::FlowTrigger/1', 'active' => true,
                        'eventTypes' => [non_existing_record_id, event_types[:mention]] }
                    ]
                  }
                ]
              }
            }
          )
        end

        it 'leaves the unknown event type out', :aggregate_failures do
          trigger = items(tool.execute).first['triggers'].first

          expect(trigger['event_types']).to eq(%w[mention])
          expect(trigger['kind']).to eq('event')
        end
      end

      def create_trigger(*traits, **attributes)
        create(:ai_flow_trigger, :for_catalog_consumer, *traits, project: project,
          ai_catalog_item_consumer: flow_consumer, **attributes)
      end
    end

    context 'when a foundational agent arrives from both root fields' do
      let(:graphql_response) do
        {
          'data' => {
            'aiCatalogConfiguredItems' => {
              'pageInfo' => { 'hasNextPage' => false, 'endCursor' => nil },
              'nodes' => [
                {
                  'id' => 'gid://gitlab/Ai::Catalog::ItemConsumer/41',
                  'enabled' => true,
                  'userPermissions' => { 'executeAiCatalogItem' => true },
                  'item' => {
                    'name' => 'GitLab Duo', 'description' => 'Answers questions.',
                    'itemType' => 'AGENT', 'foundational' => true
                  }
                }
              ]
            },
            'aiFoundationalChatAgents' => {
              'nodes' => [{ 'name' => 'GitLab Duo', 'description' => 'Answers questions.',
                            'referenceWithVersion' => 'agentic_chat/v1' }]
            }
          }
        }
      end

      before do
        allow(GitlabSchema).to receive(:execute).and_return(graphql_response)
      end

      it 'lists it once, from the foundational field' do
        result = tool.execute

        expect(items(result)).to contain_exactly(
          {
            'name' => 'GitLab Duo',
            'description' => 'Answers questions.',
            'type' => 'agent',
            'foundational' => true,
            'workflow_definition' => 'agentic_chat/v1',
            'can_start_session' => false,
            'ai_catalog_item_consumer_id' => nil
          }
        )
      end
    end

    context 'when the caller can run foundational chat agents in the project' do
      let(:agents) { chat_agent_items(execute_tool({})).index_by { |item| item['workflow_definition'] } }

      before do
        stub_licensed_features(ai_features: true)
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :access_duo_agentic_chat, project).and_return(true)
        allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(true)
      end

      it 'lists every agent with a flow version but GitLab Duo itself as startable' do
        with_flow_version = ::Ai::FoundationalChatAgent.all.select { |agent| agent.flow_version.present? }
        startable = agents.slice(*with_flow_version.map(&:workflow_definition))
          .except(*described_class::DUO_CHAT_DEFINITIONS)

        expect(startable.keys).to include('analytics_agent/v1', 'flow_creator/v1')
        expect(startable.values.pluck('can_start_session')).to all(be(true))
      end

      it 'lists an agent with no flow version as startable when it starts on Workhorse' do
        expect(agents.fetch('duo_planner/v1')).to include('can_start_session' => true)
      end

      # The route refuses its CI start, as the workflow token could not be bound to a flow.
      it 'lists an agent with no flow version as not startable when it would start in CI' do
        stub_feature_flags(mcp_all_foundational_agents_on_workhorse: false)

        expect(agents.fetch('duo_planner/v1')).to include('can_start_session' => false)
      end

      # GraphQL can list an agent the Ruby registry does not know; it has no flow version to bind.
      it 'lists an agent missing from the registry as not startable when it would start in CI' do
        stub_feature_flags(mcp_all_foundational_agents_on_workhorse: false)
        allow(::Ai::FoundationalChatAgent).to receive(:find_by_workflow_definition).and_call_original
        allow(::Ai::FoundationalChatAgent).to receive(:find_by_workflow_definition)
          .with('analytics_agent/v1').and_return(nil)

        expect(agents.fetch('analytics_agent/v1')).to include('can_start_session' => false)
      end

      it 'lists GitLab Duo itself as not startable, since list_duo_sessions leaves its sessions out' do
        expect(agents.fetch('chat')).to include('can_start_session' => false)
      end

      context 'without Ultimate' do
        before do
          stub_licensed_features(ai_features: false)
        end

        it 'lists an Ultimate-only agent as not startable, since starting it is refused', :aggregate_failures do
          allow(::Ai::FoundationalChatAgent).to receive(:find_by_workflow_definition).and_call_original
          allow(::Ai::FoundationalChatAgent).to receive(:find_by_workflow_definition)
            .with('security_analyst_agent/v1')
            .and_return(instance_double(::Ai::FoundationalChatAgent, flow_version: '^1.0.0'))

          expect(agents.fetch('security_analyst_agent/v1')).to include('can_start_session' => false)
          expect(agents.fetch('analytics_agent/v1')).to include('can_start_session' => true)
        end
      end
    end

    context 'when the caller cannot start a foundational chat agent in the project' do
      where(:remote_flows_enabled, :can_use_agentic_chat, :can_use_duo_workflow) do
        false | true  | true
        true  | false | true
        true  | true  | false
      end

      with_them do
        before do
          stub_feature_flags(mcp_duo_agent_sessions_on_workhorse: false)
          project.update!(duo_remote_flows_enabled: remote_flows_enabled)
          allow(Ability).to receive(:allowed?).and_call_original
          allow(Ability).to receive(:allowed?).with(user, :access_duo_agentic_chat, project)
            .and_return(can_use_agentic_chat)
          allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(can_use_duo_workflow)
        end

        it 'lists none of them as startable' do
          agents = chat_agent_items(execute_tool({}))

          expect(agents).not_to be_empty
          expect(agents.pluck('can_start_session')).to all(be(false))
        end
      end
    end

    context 'when a foundational agent starts on Workhorse' do
      let(:agents) { chat_agent_items(execute_tool({})).index_by { |item| item['workflow_definition'] } }
      let(:can_use_agentic_chat) { true }

      before do
        # Orbit is only listed when it is enabled.
        allow(::Ai::Orbit::Settings).to receive(:agent_enabled?).and_return(true)
        project.update!(duo_remote_flows_enabled: false)
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :access_duo_agentic_chat, project)
          .and_return(can_use_agentic_chat)
        allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(false)
      end

      it 'lists them as startable under the agentic chat checks alone', :aggregate_failures do
        expect(agents['analytics_agent/v1']).to include('can_start_session' => true)
        expect(agents['orbit_agent/v1']).to include('can_start_session' => true)
      end

      it 'keeps an agent that declares a workspace on the CI checks without mcp_all_foundational_agents_on_workhorse' do
        stub_feature_flags(mcp_all_foundational_agents_on_workhorse: false)

        expect(agents['orbit_agent/v1']).to include('can_start_session' => false)
      end

      context 'when the caller cannot use agentic chat' do
        let(:can_use_agentic_chat) { false }

        it 'lists it as not startable' do
          expect(agents['analytics_agent/v1']).to include('can_start_session' => false)
        end
      end
    end

    context 'when the caller is paginating' do
      it 'does not repeat the foundational chat agents on later pages' do
        first_page = execute_tool(first: 1)
        expect(chat_agent_items(first_page)).not_to be_empty

        cursor = first_page.dig(:structuredContent, 'pageInfo', 'endCursor')

        expect(chat_agent_items(execute_tool(first: 1, after: cursor))).to be_empty
      end
    end

    context 'when only flows are asked for' do
      it 'leaves the foundational chat agents out' do
        expect(chat_agent_items(execute_tool(item_type: 'flow'))).to be_empty
      end
    end

    context 'when the caller cannot read a consumer item' do
      before do
        allow(GitlabSchema).to receive(:execute).and_return(
          {
            'data' => {
              'aiCatalogConfiguredItems' => {
                'pageInfo' => { 'hasNextPage' => false, 'endCursor' => nil },
                'nodes' => [
                  { 'id' => 'gid://gitlab/Ai::Catalog::ItemConsumer/99', 'enabled' => true,
                    'userPermissions' => { 'executeAiCatalogItem' => true }, 'item' => nil }
                ]
              }
            }
          }
        )
      end

      it 'drops it rather than emitting a row of nulls' do
        expect(items(tool.execute)).to be_empty
      end
    end

    context 'when the connection is missing its nodes' do
      before do
        allow(GitlabSchema).to receive(:execute).and_return(
          { 'data' => { 'aiCatalogConfiguredItems' => { 'pageInfo' => { 'hasNextPage' => false } } } }
        )
      end

      it 'reports that the operation returned no data' do
        result = tool.execute

        expect(result).to include(isError: true)
        expect(result[:content].first[:text]).to include('Operation returned no data')
      end
    end

    context 'when the query returns errors' do
      before do
        allow(GitlabSchema).to receive(:execute).and_return({ 'errors' => [{ 'message' => 'Boom' }] })
      end

      it 'surfaces the error' do
        result = tool.execute

        expect(result).to include(isError: true)
        expect(result[:content].first[:text]).to include('Boom')
      end
    end
  end

  def execute_tool(extra_params)
    described_class.new(current_user: user, params: params.merge(extra_params), access_token: nil).execute
  end

  def items(result)
    result.dig(:structuredContent, 'items')
  end

  # Foundational chat agents come from a fixed list the instance owns, so assertions about
  # what this project configured have to look past them.
  def chat_agent_items(result)
    items(result).select { |item| item['type'] == 'agent' && item['foundational'] }
  end

  def catalog_items(result)
    items(result) - chat_agent_items(result)
  end

  def item_names(result)
    catalog_items(result).map { |item| item['name'] }
  end
end
