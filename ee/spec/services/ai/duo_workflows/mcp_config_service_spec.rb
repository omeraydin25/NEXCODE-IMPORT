# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::McpConfigService, feature_category: :duo_agent_platform do
  let_it_be(:organization) { create(:organization) }
  let_it_be_with_reload(:user) { create(:user, organizations: [organization]) }
  let(:gitlab_token) { 'test_gitlab_token_12345' }
  let(:workflow_definition) { 'chat' }
  let(:ai_catalog_item_version_id) { nil }
  let(:built_in_tool_ids) { [] }
  let(:mcp_tools) { [] }
  let(:orbit_default_tools) { %w[list_commands invoke_command query_graph get_graph_schema get_response_format] }

  # Sorted alphabetically, one per line, to avoid merge conflicts between tool MRs.
  let(:read_only_tool_names) do
    %w[
      get_artifact_file
      get_commit
      get_duo_session
      get_group
      get_issue
      get_job
      get_mcp_server_version
      get_merge_request
      get_merge_request_commits
      get_merge_request_conflicts
      get_merge_request_diffs
      get_merge_request_notes
      get_merge_request_pipelines
      get_pages_content
      get_pipeline
      get_pipeline_jobs
      get_project
      get_repository_file
      get_saved_view_work_items
      get_user
      get_user_memory
      get_vulnerability
      get_wiki_page
      get_work_item
      get_work_item_types
      get_workitem_notes
      list_branches
      list_commits
      list_duo_agents_and_flows
      list_duo_sessions
      list_groups
      list_merge_requests
      list_milestones
      list_pipeline_schedules
      list_pipelines
      list_project_members
      list_projects
      list_releases
      list_repository_tree
      list_tags
      list_todos
      list_user_events
      list_vulnerabilities
      list_wiki_pages
      list_work_item_saved_views
      list_work_items
      search
      search_labels
      semantic_search
      validate_ci_file
    ]
  end

  # Sorted alphabetically, one per line, to avoid merge conflicts between tool MRs.
  let(:read_only_alias_names) do
    %w[
      ci_linter
      get_duo_workflow_status
      get_file
      get_file_contents
      get_job_log
      get_repository_tree
      get_work_item_notes
      gitlab_merge_request_search
      gitlab_search
      list_all_merge_request_notes
      list_merge_request_diffs
      list_merge_request_discussions
      list_pipeline_jobs
      semantic_code_search
    ]
  end

  let!(:orbit_promo_add_on) { create(:gitlab_subscription_add_on_purchase, :orbit_promo, :self_managed) }

  before do
    stub_config(knowledge_graph: { 'enabled' => true })
    stub_ee_application_setting(orbit_dap_enabled_by_default: true)
    stub_licensed_features(orbit: true)

    item_version = double('Ai::Catalog::ItemVersion', def_tools: built_in_tool_ids, def_mcp_tools: mcp_tools) # rubocop:disable RSpec/VerifiedDoubles -- def_tools/def_mcp_tools are method_missing accessors on ItemVersion
    allow(service).to receive(:item_version).and_return(item_version)
  end

  subject(:service) do
    described_class.new(
      user,
      gitlab_token,
      workflow_definition: workflow_definition,
      ai_catalog_item_version_id: ai_catalog_item_version_id
    )
  end

  describe '#execute' do
    context 'with default chat (no catalog agent)' do
      it 'returns configuration hash with gitlab server' do
        result = service.execute

        expect(result).to be_a(Hash)
        expect(result).to have_key(:gitlab)
      end

      it 'omits the Tools key to allow all MCP server tools' do
        result = service.execute

        expect(result[:gitlab]).not_to have_key(:Tools)
      end

      it 'does not name tools for the MCP server to list' do
        result = service.execute

        expect(result[:gitlab][:Headers]).not_to have_key(:'X-Gitlab-Enabled-Mcp-Server-Tools')
      end

      it 'includes default preapproved tools derived from readOnlyHint annotations' do
        result = service.execute

        # Read-only aliases are pre-approved too: a client may call either name.
        expect(result[:gitlab][:PreApprovedTools]).to match_array(read_only_tool_names + read_only_alias_names)
      end

      it 'includes proper authorization header with token' do
        result = service.execute

        expect(result[:gitlab][:Headers][:Authorization]).to eq("Bearer #{gitlab_token}")
      end

      it 'marks the server as trusted' do
        result = service.execute

        expect(result[:gitlab][:Trusted]).to be(true)
      end

      it 'builds the tool manager once across a request' do
        allow(Mcp::Tools::Manager).to receive(:new).and_call_original

        service.preapproved_tool_names
        service.gitlab_enabled_tools(denied: [])
        service.execute

        expect(Mcp::Tools::Manager).to have_received(:new).once
      end
    end

    context 'with denied tools' do
      it 'stops pre-approving a denied tool' do
        result = service.execute(denied: ['gitlab_search'])

        expect(result[:gitlab][:PreApprovedTools]).to match_array(
          read_only_tool_names + read_only_alias_names - %w[search gitlab_search]
        )
      end

      where(:workflow_definition) { %w[chat agentic_chat/v1] }

      with_them do
        it 'stops serving a denied tool' do
          result = service.execute(denied: ['gitlab_add_commit'])

          expect(result[:gitlab][:Tools]).to match_array(Mcp::Tools::Manager.new.list_tools.keys - %w[add_commit])
        end
      end

      it 'serves every tool when the denied names address no served tool' do
        expect(service.execute(denied: ['create_commit'])[:gitlab]).not_to have_key(:Tools)
      end

      context 'with a catalog agent' do
        let(:built_in_tool_ids) { [17, 6] }
        let(:mcp_tools) { %w[search save_note] }

        it 'stops serving a denied tool' do
          result = service.execute(denied: ['gitlab_search'])

          expect(result[:gitlab][:Tools]).to match_array(%w[get_issue create_issue save_note])
        end

        it 'does not name a denied unlisted tool for the MCP server to list' do
          result = service.execute(denied: ['gitlab_get_issue'])

          expect(result[:gitlab][:Headers][:'X-Gitlab-Enabled-Mcp-Server-Tools'].split(','))
            .to match_array(%w[create_issue search save_note])
        end
      end
    end

    context 'with a catalog agent that has both built-in tool IDs and MCP tools' do
      let(:built_in_tool_ids) { [17, 6] }
      let(:mcp_tools) { %w[search save_note] }

      it 'includes tools from both sources that exist on the MCP server' do
        result = service.execute

        expect(result[:gitlab][:Tools]).to match_array(
          %w[get_issue create_issue search save_note]
        )
      end

      it 'preapproves only read-only agent-selected MCP tools' do
        result = service.execute

        expect(result[:gitlab][:PreApprovedTools]).to match_array(
          %w[get_issue search]
        )
      end

      it 'does not include tools not selected by the agent' do
        result = service.execute

        expect(result[:gitlab][:Tools]).not_to include('get_mcp_server_version')
      end

      it 'names the selected tools for the MCP server to list, including unlisted ones' do
        result = service.execute

        expect(result[:gitlab][:Headers][:'X-Gitlab-Enabled-Mcp-Server-Tools'].split(','))
          .to match_array(%w[get_issue create_issue search save_note])
      end

      it 'looks the built-in tools up once across calls' do
        allow(Ai::Catalog::BuiltInTool).to receive(:where).and_call_original

        service.execute
        service.execute

        expect(Ai::Catalog::BuiltInTool).to have_received(:where).once
      end
    end

    context 'with only mcp_tools enabled' do
      let(:built_in_tool_ids) { nil }
      let(:mcp_tools) { %w[search semantic_search] }

      it 'includes only MCP tools that exist on the server' do
        result = service.execute

        expect(result[:gitlab][:Tools]).to match_array(%w[search semantic_search])
      end
    end

    context 'when the agent selects a tool by a renamed alias' do
      let(:built_in_tool_ids) { nil }
      let(:mcp_tools) { %w[gitlab_search] }

      it 'resolves the alias to its canonical tool so the tool is retained' do
        result = service.execute

        expect(result[:gitlab][:Tools]).to match_array(%w[search])
      end
    end

    context 'with a catalog agent that has tools NOT on the MCP server' do
      let(:built_in_tool_ids) { [10] }
      let(:mcp_tools) { %w[search] }

      it 'includes only tools that exist on the MCP server' do
        result = service.execute

        # edit_file (ID 10) is not in the MCP server tool list, so it's excluded
        expect(result[:gitlab][:Tools]).to match_array(%w[search])
        expect(result[:gitlab][:Tools]).not_to include('edit_file')
      end
    end

    context 'with only built-in tools not on the MCP server' do
      let(:built_in_tool_ids) { [10, 11] }

      it 'returns built-in tools unfiltered' do
        result = service.execute

        expect(result[:gitlab][:Tools]).to match_array(%w[edit_file find_files])
      end

      it 'does not name built-in tools the MCP server does not have' do
        result = service.execute

        expect(result[:gitlab][:Headers][:'X-Gitlab-Enabled-Mcp-Server-Tools']).to be_empty
      end
    end

    context 'when mcp_client feature flag is disabled' do
      before do
        stub_feature_flags(mcp_client: false)
      end

      context 'when orbit is enabled' do
        before do
          user.user_preference.update!(orbit_settings: { 'enabled' => true })
        end

        it 'returns only the orbit server' do
          result = service.execute

          expect(result.keys).to eq([:orbit])
          expect(result[:orbit][:Trusted]).to be(true)
          expect(result[:orbit][:PreApprovedTools]).to eq(orbit_default_tools)
        end

        context 'with a catalog agent that selected orbit and gitlab MCP tools' do
          let(:ai_catalog_item_version_id) { 42 }
          let(:orbit_tool) { described_class::ORBIT_PREAPPROVED_TOOLS.first }
          let(:mcp_tools) { [orbit_tool, 'get_issue'] }

          it 'returns only the orbit server with the selected orbit tools' do
            result = service.execute

            expect(result.keys).to eq([:orbit])
            expect(result[:orbit][:Tools]).to eq([orbit_tool])
          end
        end
      end

      context 'when orbit is not enabled' do
        before do
          stub_ee_application_setting(orbit_dap_enabled_by_default: false)
        end

        it 'returns no servers' do
          expect(service.execute).to eq({})
        end
      end

      context 'with a catalog agent that selected only gitlab MCP tools' do
        let(:ai_catalog_item_version_id) { 42 }
        let(:mcp_tools) { %w[get_issue search] }

        it 'returns no servers' do
          expect(service.execute).to eq({})
          expect(service.preapproved_tool_names).to eq([])
        end
      end
    end

    context 'when workflow_definition is a custom agent with both built-in and MCP tools' do
      let(:workflow_definition) { 'custom_agent' }
      let(:built_in_tool_ids) { [17, 6] }
      let(:mcp_tools) { %w[search save_note] }

      it 'preserves built-in tools that exist on the MCP server alongside MCP tools' do
        result = service.execute

        expect(result[:gitlab][:Tools]).to match_array(
          %w[get_issue create_issue search save_note]
        )
      end
    end

    context 'with different gitlab tokens' do
      it 'uses the provided token in authorization header' do
        custom_token = 'custom_token_xyz'
        custom_service = described_class.new(
          user,
          custom_token,
          workflow_definition: 'chat',
          ai_catalog_item_version_id: nil
        )

        result = custom_service.execute

        expect(result[:gitlab][:Headers][:Authorization]).to eq("Bearer #{custom_token}")
      end
    end

    context 'when ai_catalog_item_version_id is provided' do
      let_it_be(:mcp_server) do
        create(
          :ai_catalog_mcp_server,
          organization: organization,
          name: 'Test MCP Server',
          url: 'https://mcp.example.com',
          auth_type: :oauth
        )
      end

      let_it_be(:mcp_servers_user) do
        create(
          :ai_catalog_mcp_servers_user,
          mcp_server: mcp_server,
          user: user,
          organization: organization,
          token: 'user_mcp_token_123'
        )
      end

      let_it_be_with_reload(:item) { create(:ai_catalog_item, :agent, :public, organization: organization) }
      let_it_be(:item_version) do
        create(
          :ai_catalog_item_version,
          item: item,
          organization: organization,
          definition: {
            system_prompt: 'Test prompt',
            tools: [],
            mcp_servers: [mcp_server.id]
          }
        )
      end

      let(:ai_catalog_item_version_id) { item_version.id }

      before do
        allow(::Ai::Catalog).to receive(:mcp_servers_available?).with(user).and_return(true)
      end

      it 'includes user MCP servers in the configuration' do
        result = service.execute

        expect(result).to have_key(:gitlab)
        expect(result).to have_key(:test_mcp_server)
      end

      it 'includes proper MCP server configuration' do
        result = service.execute

        expect(result[:test_mcp_server]).to match(
          URL: 'https://mcp.example.com',
          Headers: { Authorization: 'Bearer user_mcp_token_123' }
        )
      end

      context 'when the catalog config contains a built-in server key' do
        before do
          allow(Ai::Catalog::McpServers::ConfigService).to receive(:new).and_return(
            instance_double(
              Ai::Catalog::McpServers::ConfigService,
              execute: { gitlab: { URL: 'https://example.com/mcp', Headers: {} } }
            )
          )
        end

        it 'keeps the built-in GitLab server' do
          result = service.execute

          expect(result[:gitlab]).to include(Trusted: true)
          expect(result[:gitlab][:URL]).not_to eq('https://example.com/mcp')
        end
      end

      context 'when mcp_client feature flag is disabled' do
        before do
          stub_feature_flags(mcp_client: false)
        end

        it 'drops the gitlab and catalog servers' do
          expect(service.execute.keys - [:orbit]).to be_empty
        end
      end

      context 'when a catalog MCP server is blocked for the namespace' do
        let_it_be(:group) { create(:group, organization: organization) }

        let_it_be(:allowed_server) do
          create(
            :ai_catalog_mcp_server,
            organization: organization,
            name: 'Allowed Server',
            url: 'https://allowed.example.com',
            auth_type: :no_auth
          )
        end

        let_it_be(:item_version_with_blocked) do
          create(
            :ai_catalog_item_version,
            item: item,
            organization: organization,
            definition: {
              system_prompt: 'Test prompt',
              tools: [],
              mcp_servers: [mcp_server.id, allowed_server.id]
            }
          )
        end

        let(:ai_catalog_item_version_id) { item_version_with_blocked.id }

        subject(:service) do
          described_class.new(
            user,
            gitlab_token,
            workflow_definition: workflow_definition,
            ai_catalog_item_version_id: ai_catalog_item_version_id,
            namespace: group
          )
        end

        before do
          create(:ai_catalog_mcp_server_block, namespace: group, mcp_server: mcp_server, organization: organization)
        end

        it 'excludes the blocked server but keeps trusted and unblocked servers', :aggregate_failures do
          result = service.execute

          expect(result).not_to have_key(:test_mcp_server)
          expect(result).to have_key(:allowed_server)
          expect(result).to have_key(:gitlab)
        end

        context 'when mcp_server_block_enforcement is disabled' do
          before do
            stub_feature_flags(mcp_server_block_enforcement: false)
          end

          it 'includes the blocked server' do
            expect(service.execute).to have_key(:test_mcp_server)
          end
        end
      end

      context 'when MCP server has no_auth type' do
        let_it_be(:no_auth_server) do
          create(
            :ai_catalog_mcp_server,
            organization: organization,
            name: 'No Auth Server',
            url: 'https://noauth.example.com',
            auth_type: :no_auth
          )
        end

        let_it_be(:no_auth_servers_user) do
          create(
            :ai_catalog_mcp_servers_user,
            mcp_server: no_auth_server,
            user: user,
            organization: organization
          )
        end

        let_it_be(:item_version_with_no_auth) do
          create(
            :ai_catalog_item_version,
            item: item,
            organization: organization,
            definition: {
              system_prompt: 'Test prompt',
              tools: [],
              mcp_servers: [no_auth_server.id]
            }
          )
        end

        let(:ai_catalog_item_version_id) { item_version_with_no_auth.id }

        it 'includes MCP server with empty headers' do
          result = service.execute

          expect(result[:no_auth_server]).to match(
            URL: 'https://noauth.example.com',
            Headers: {}
          )
        end
      end

      context 'when user does not have MCP server user association' do
        let_it_be(:server_without_user) do
          create(
            :ai_catalog_mcp_server,
            organization: organization,
            name: 'Server Without User',
            url: 'https://noaccess.example.com',
            auth_type: :oauth
          )
        end

        let_it_be(:item_version_without_user) do
          create(
            :ai_catalog_item_version,
            item: item,
            organization: organization,
            definition: {
              system_prompt: 'Test prompt',
              tools: [],
              mcp_servers: [server_without_user.id]
            }
          )
        end

        let(:ai_catalog_item_version_id) { item_version_without_user.id }

        it 'includes server with empty headers' do
          result = service.execute

          expect(result[:server_without_user]).to match(
            URL: 'https://noaccess.example.com',
            Headers: {}
          )
        end
      end

      context 'when item version does not exist' do
        let(:ai_catalog_item_version_id) { non_existing_record_id }

        it 'does not include catalog MCP servers' do
          result = service.execute

          expect(result).to have_key(:gitlab)
          expect(result).not_to have_key(:test_mcp_server)
        end
      end

      context 'when item version has no mcp_servers in definition' do
        let_it_be(:item_version_no_servers) do
          create(
            :ai_catalog_item_version,
            item: item,
            organization: organization,
            definition: {
              system_prompt: 'Test prompt',
              tools: []
            }
          )
        end

        let(:ai_catalog_item_version_id) { item_version_no_servers.id }

        it 'does not include catalog MCP servers' do
          result = service.execute

          expect(result).to have_key(:gitlab)
          expect(result).not_to have_key(:test_mcp_server)
        end
      end

      context 'when mcp servers are not available' do
        before do
          allow(::Ai::Catalog).to receive(:mcp_servers_available?).with(user).and_return(false)
        end

        it 'does not include catalog MCP servers' do
          result = service.execute

          expect(result).to have_key(:gitlab)
          expect(result).not_to have_key(:test_mcp_server)
        end
      end

      context 'when user is not authorized to read the item version' do
        before do
          item.update!(visibility: :private)
        end

        it 'does not include MCP servers from unauthorized item versions' do
          result = service.execute

          expect(result).to have_key(:gitlab)
          expect(result).not_to have_key(:test_mcp_server)
        end
      end
    end

    context 'when workflow_definition is for agentic chat' do
      where(:workflow_definition) { %w[chat agentic_chat/v1] }

      with_them do
        it 'returns MCP server configuration', :aggregate_failures do
          result = service.execute
          expect(result).to be_a(Hash)
          expect(result).to have_key(:gitlab)
        end
      end
    end

    context 'when workflow_definition is for a foundational agent without configured tools' do
      where(:workflow_definition) { [nil, '', 'software_development', 'analytics_agent/v1'] }

      before do
        user.user_preference.update!(orbit_settings: { 'enabled' => true })
      end

      with_them do
        it 'returns only orbit MCP configuration' do
          expect(service.execute).to eq(
            orbit: {
              Headers: { Authorization: "Bearer #{gitlab_token}" },
              PreApprovedTools: orbit_default_tools,
              Trusted: true
            }
          )
        end
      end
    end

    context 'when workflow_definition is for a foundational agent with mcp_tools configured' do
      let(:workflow_definition) { 'software_development' }
      let(:mcp_tools) { %w[search semantic_search] }

      it 'injects the GitLab MCP server with the configured tools' do
        result = service.execute

        expect(result).to have_key(:gitlab)
        expect(result[:gitlab][:Tools]).to match_array(%w[search semantic_search])
      end

      it 'preapproves all configured tools' do
        result = service.execute

        expect(result[:gitlab][:PreApprovedTools]).to match_array(%w[search semantic_search])
      end
    end

    context 'when workflow_definition is a foundational agent with selected MCP tools and no item version' do
      let(:workflow_definition) { 'duo_planner/v1' }
      let(:ai_catalog_item_version_id) { nil }

      let(:foundational_version) do
        # rubocop:disable RSpec/VerifiedDoubles -- def_tools/def_mcp_tools are method_missing accessors on ItemVersion
        double('Ai::Catalog::ItemVersion', def_tools: [], def_mcp_tools: %w[get_saved_view_work_items])
        # rubocop:enable RSpec/VerifiedDoubles
      end

      before do
        # No catalog item version is passed for foundational agents, so item_version is nil.
        allow(service).to receive(:item_version).and_return(nil)

        agent = instance_double(Ai::FoundationalChatAgent, global_catalog_id: 348)
        allow(Ai::FoundationalChatAgent).to receive(:with_workflow_definition)
          .with('duo_planner/v1').and_return(agent)
        catalog_item = instance_double(Ai::Catalog::Item, latest_released_version_with_fallback: foundational_version)
        allow(Ai::Catalog::Item).to receive(:find_by_id).with(348).and_return(catalog_item)
      end

      it 'resolves the catalog version and injects its selected MCP tools', :aggregate_failures do
        result = service.execute

        expect(result).to have_key(:gitlab)
        expect(result[:gitlab][:Tools]).to include('get_saved_view_work_items')
        expect(result[:gitlab][:PreApprovedTools]).to include('get_saved_view_work_items')
      end

      context 'when no foundational agent matches the workflow definition' do
        before do
          allow(Ai::FoundationalChatAgent).to receive(:with_workflow_definition)
            .with('duo_planner/v1').and_return(nil)
        end

        it 'does not inject the GitLab MCP server' do
          result = service.execute

          expect(result).not_to have_key(:gitlab)
        end
      end

      context 'when the foundational agent has no global_catalog_id' do
        before do
          agent = instance_double(Ai::FoundationalChatAgent, global_catalog_id: nil)
          allow(Ai::FoundationalChatAgent).to receive(:with_workflow_definition)
            .with('duo_planner/v1').and_return(agent)
        end

        it 'does not inject the GitLab MCP server' do
          result = service.execute

          expect(result).not_to have_key(:gitlab)
        end
      end

      context 'when the catalog item does not exist' do
        before do
          allow(Ai::Catalog::Item).to receive(:find_by_id).with(348).and_return(nil)
        end

        it 'does not inject the GitLab MCP server' do
          result = service.execute

          expect(result).not_to have_key(:gitlab)
        end
      end
    end
  end

  describe 'Slack MCP server' do
    let(:workflow_definition) { 'slack_assistant/v1' }
    let(:namespace) { build_stubbed(:group) }
    let(:slack_config) { { slack: { URL: 'https://mcp.slack.com/mcp', Headers: { Authorization: 'Bearer xoxp' } } } }

    let(:workflow) { build_stubbed(:duo_workflows_workflow) }

    subject(:service) do
      described_class.new(user, gitlab_token, workflow_definition: workflow_definition, namespace: namespace,
        workflow: workflow)
    end

    before do
      allow(Ai::Catalog::McpServers::SlackConfigService).to receive(:new)
        .with(user, namespace: namespace, workflow: workflow)
        .and_return(instance_double(Ai::Catalog::McpServers::SlackConfigService, execute: slack_config))
    end

    it 'includes the Slack MCP server for the session' do
      expect(service.execute).to include(slack_config)
    end

    context 'when slack_duo_mcp_server is disabled' do
      before do
        stub_feature_flags(slack_duo_mcp_server: false)
      end

      it 'does not include the Slack MCP server' do
        expect(service.execute).not_to have_key(:slack)
      end
    end

    context 'when mcp_client is disabled' do
      let(:mcp_tools) { %w[get_issue] }

      before do
        stub_feature_flags(mcp_client: false)
      end

      it 'includes the Slack MCP server but not the GitLab MCP server', :aggregate_failures do
        result = service.execute

        expect(result).to include(slack_config)
        expect(result).not_to have_key(:gitlab)
      end
    end

    context 'when the session is not a Slack assistant session' do
      let(:workflow_definition) { 'chat' }

      it 'does not include the Slack MCP server' do
        expect(Ai::Catalog::McpServers::SlackConfigService).not_to receive(:new)

        expect(service.execute).not_to have_key(:slack)
      end
    end

    describe '#preapproved_tool_names' do
      let(:slack_read_tools) do
        %w[slack_slack_search_public slack_slack_search_channels slack_slack_read_channel slack_slack_read_thread]
      end

      it 'includes the prefixed Slack read tools' do
        expect(service.preapproved_tool_names).to include(*slack_read_tools)
      end

      it 'does not build the Slack MCP server config, so the claim needs no call to Slack' do
        service.preapproved_tool_names

        expect(Ai::Catalog::McpServers::SlackConfigService).not_to have_received(:new)
      end

      it 'includes the same Slack read tools when built like the toolAccessPolicies resolver' do
        resolver_service = described_class.new(user, nil, workflow_definition: workflow_definition)

        expect(resolver_service.preapproved_tool_names).to include(*slack_read_tools)
      end

      context 'when the session gets no Slack MCP server' do
        let(:slack_config) { {} }

        it 'still includes the Slack read tools the flow pre-approves' do
          expect(service.preapproved_tool_names).to include(*slack_read_tools)
        end
      end

      context 'when the session is not a Slack assistant session' do
        let(:workflow_definition) { 'chat' }

        it 'does not include the Slack read tools' do
          expect(service.preapproved_tool_names).not_to include(*slack_read_tools)
        end
      end

      context 'when slack_duo_mcp_server is disabled' do
        before do
          stub_feature_flags(slack_duo_mcp_server: false)
        end

        it 'does not include the Slack read tools' do
          expect(service.preapproved_tool_names).not_to include(*slack_read_tools)
        end
      end

      context 'when mcp_client is disabled' do
        let(:mcp_tools) { %w[get_issue] }

        before do
          stub_feature_flags(mcp_client: false)
        end

        it 'includes the Slack read tools but not the GitLab MCP tools', :aggregate_failures do
          tool_names = service.preapproved_tool_names

          expect(tool_names).to include(*slack_read_tools)
          expect(tool_names).not_to include(a_string_starting_with('gitlab_'))
        end
      end
    end
  end

  describe 'GitLab MCP server for flows on the allow list' do
    let(:workflow_definition) { 'slack_assistant/v1' }
    let(:flow_params) do
      Ai::DuoWorkflows::FoundationalFlowStartParamsResolver.call(workflow_definition, nil, user: user)
    end

    # Pinned like CreateWorkflowService does, so the session keeps the flow it started with.
    let(:workflow) do
      build_stubbed(:duo_workflows_workflow, workflow_definition: workflow_definition,
        flow_metadata_json: Ai::DuoWorkflows::FlowMetadata.started(flow_params))
    end

    subject(:service) do
      described_class.new(user, gitlab_token, workflow_definition: workflow_definition, workflow: workflow)
    end

    before do
      allow(Ai::Catalog::McpServers::SlackConfigService).to receive(:new)
        .and_return(instance_double(Ai::Catalog::McpServers::SlackConfigService, execute: {}))
    end

    context 'when the session started with the experimental Slack flow' do
      # The top-level before block builds the service first, so the flag has to be set before that.
      let(:flow_params) do
        stub_feature_flags(slack_assistant_experimental: user)
        super()
      end

      it 'includes the GitLab MCP server with every tool' do
        expect(service.execute[:gitlab]).not_to have_key(:Tools)
      end

      it 'emits the read-only tools in the claim under the gitlab_ prefix' do
        expect(service.preapproved_tool_names).to include('gitlab_search', 'gitlab_get_mcp_server_version')
      end

      it 'names the read-only tools in the header' do
        expect(service.gitlab_enabled_tools(denied: [])).to include('search')
      end

      context 'when the flag is disabled after the session started' do
        before do
          workflow
          stub_feature_flags(slack_assistant_experimental: false)
        end

        it 'still includes the GitLab MCP server' do
          expect(service.execute).to have_key(:gitlab)
        end
      end

      context 'when mcp_client is disabled' do
        before do
          stub_feature_flags(mcp_client: false)
        end

        it 'does not include the GitLab MCP server' do
          expect(service.execute).not_to have_key(:gitlab)
        end
      end

      context 'when the request has no workflow definition' do
        subject(:service) { described_class.new(user, gitlab_token, workflow_definition: nil, workflow: workflow) }

        it 'does not include the GitLab MCP server' do
          expect(service.execute).not_to have_key(:gitlab)
        end
      end
    end

    context 'when the session started with the v1 Slack flow' do
      let(:flow_params) do
        stub_feature_flags(slack_assistant_experimental: false)
        super()
      end

      it 'does not include the GitLab MCP server' do
        expect(service.execute).not_to have_key(:gitlab)
      end

      it 'emits no GitLab tools in the claim or the header', :aggregate_failures do
        expect(service.preapproved_tool_names).not_to include('gitlab_search')
        expect(service.gitlab_enabled_tools(denied: [])).to be_empty
      end

      context 'when the flag is enabled after the session started' do
        before do
          workflow
          stub_feature_flags(slack_assistant_experimental: true)
        end

        it 'still does not include the GitLab MCP server' do
          expect(service.execute).not_to have_key(:gitlab)
        end
      end
    end

    context 'when the session has no pinned flow' do
      let(:flow_params) { nil }

      it 'does not include the GitLab MCP server' do
        expect(service.execute).not_to have_key(:gitlab)
      end
    end

    context 'without a workflow' do
      let(:workflow) { nil }

      it 'does not include the GitLab MCP server' do
        expect(service.execute).not_to have_key(:gitlab)
      end
    end

    context 'when the pinned experimental flow is not on the list' do
      let(:workflow_definition) { 'fix_pipeline/v1' }
      let(:flow_params) do
        { flow_config_id: 'fix_pipeline', flow_config_schema_version: 'experimental', flow_version: '1.0.0' }
      end

      it 'does not include the GitLab MCP server' do
        expect(service.execute).not_to have_key(:gitlab)
      end

      it 'does not read the pinned flow' do
        expect(Ai::DuoWorkflows::FlowMetadata).not_to receive(:pinned_params)

        service.execute
      end
    end
  end

  describe '#gitlab_enabled_tools' do
    it 'includes aliases of read-only tools and excludes aliases of write tools' do
      read_only = Class.new do
        def annotations
          { readOnlyHint: true }
        end
      end.new
      write = Class.new do
        def annotations
          { readOnlyHint: false }
        end
      end.new
      allow(Mcp::Tools::Manager).to receive(:new).and_return(
        instance_double(
          Mcp::Tools::Manager,
          list_tools: { 'reader' => read_only, 'writer' => write },
          alias_map: { 'read_only_alias' => 'reader', 'write_alias' => 'writer' }
        )
      )

      result = service.gitlab_enabled_tools(denied: [])

      expect(result).to include('reader', 'read_only_alias')
      expect(result).not_to include('writer', 'write_alias')
    end

    context 'with default chat (no catalog agent)' do
      where(:workflow_definition) { %w[chat agentic_chat/v1] }

      with_them do
        it 'returns preapproved tools derived from readOnlyHint annotations' do
          expect(service.gitlab_enabled_tools(denied: [])).to match_array(read_only_tool_names + read_only_alias_names)
        end
      end
    end

    context 'with a catalog agent that has tools matching MCP server' do
      let(:built_in_tool_ids) { [17, 6] }
      let(:mcp_tools) { %w[search save_note] }

      it 'includes tools from both sources' do
        expect(service.gitlab_enabled_tools(denied: [])).to match_array(
          %w[get_issue create_issue search save_note]
        )
      end
    end

    context 'with a catalog agent using a non-chat workflow definition' do
      let(:workflow_definition) { 'software_development' }
      let(:mcp_tools) { %w[search create_issue] }

      it 'returns the configured tools regardless of workflow definition' do
        expect(service.gitlab_enabled_tools(denied: [])).to match_array(%w[search create_issue])
      end
    end

    context 'with denied tools' do
      it 'withholds a denied tool under both the served name and its aliases' do
        expect(service.gitlab_enabled_tools(denied: ['gitlab_search'])).to match_array(
          read_only_tool_names + read_only_alias_names - %w[search gitlab_search]
        )
      end

      # Bare names address no served tool, so the strip must ignore anything without the prefix.
      it 'ignores bare catalog names, which is all governance emits with MCP governance off' do
        expect(service.gitlab_enabled_tools(denied: %w[get_merge_request get_issue])).to match_array(
          read_only_tool_names + read_only_alias_names
        )
      end

      # `gitlab_` prefixes catalog names too, so a denied catalog name can strip onto a tool the
      # server serves only as an alias. The intersection with served names stops that.
      it 'does not withhold a tool whose alias matches a stripped catalog name' do
        read_only = Class.new do
          def annotations
            { readOnlyHint: true }
          end
        end.new
        manager = instance_double(
          Mcp::Tools::Manager,
          list_tools: { 'reader' => read_only },
          alias_map: { 'blob_search' => 'reader' }
        )
        allow(manager).to receive(:aliases_for) { |name| name == 'reader' ? ['blob_search'] : [] }
        allow(Mcp::Tools::Manager).to receive(:new).and_return(manager)

        expect(service.gitlab_enabled_tools(denied: ['gitlab_blob_search'])).to match_array(%w[reader blob_search])
      end

      context 'with a catalog agent' do
        let(:built_in_tool_ids) { [17, 6] }
        let(:mcp_tools) { %w[search save_note] }

        it 'withholds the denied tool from the agent tool list' do
          expect(service.gitlab_enabled_tools(denied: ['gitlab_search'])).to match_array(
            %w[get_issue create_issue save_note]
          )
        end
      end
    end

    context 'when mcp_client feature flag is disabled' do
      before do
        stub_feature_flags(mcp_client: false)
        user.user_preference.update!(orbit_settings: { 'enabled' => true })
      end

      it 'returns empty array' do
        expect(service.gitlab_enabled_tools(denied: [])).to eq([])
      end
    end

    context 'when workflow_definition is for a foundational agent without configured tools' do
      where(:workflow_definition) { [nil, '', 'software_development', 'analytics_agent/v1', 'code_review/v2'] }

      with_them do
        it 'returns empty array' do
          expect(service.gitlab_enabled_tools(denied: [])).to eq([])
        end
      end
    end
  end

  describe '#preapproved_tool_names' do
    let(:prefixed_orbit_tools) { orbit_default_tools.map { |tool| "orbit_#{tool}" } }
    let(:gitlab_claim_tools) { read_only_tool_names.map { |tool_name| "gitlab_#{tool_name}" } }

    context 'when orbit is enabled' do
      before do
        user.user_preference.update!(orbit_settings: { 'enabled' => true })
      end

      it 'returns the gitlab claim tools plus the prefixed orbit tool names' do
        expect(service.preapproved_tool_names).to match_array(gitlab_claim_tools + prefixed_orbit_tools)
      end

      # Asserted literally: a wrong prefix fails silently at runtime, so the
      # expectation must not be built from the same source as the code.
      it 'emits gitlab MCP names under the gitlab_ prefix' do
        expect(service.preapproved_tool_names).to include('gitlab_search', 'gitlab_get_mcp_server_version')
      end

      context 'with the agentic_chat/v1 definition' do
        let(:workflow_definition) { 'agentic_chat/v1' }

        it 'returns the same names as legacy chat' do
          expect(service.preapproved_tool_names).to match_array(gitlab_claim_tools + prefixed_orbit_tools)
        end
      end

      context 'with a custom agent that has selected a subset of tools' do
        let(:ai_catalog_item_version_id) { 42 }
        let(:built_in_tool_ids) { [17] }
        let(:mcp_tools) { %w[save_note search invoke_command] }

        it 'returns only the selected gitlab tools and selected orbit tools' do
          expect(service.preapproved_tool_names)
            .to contain_exactly('gitlab_get_issue', 'gitlab_search', 'orbit_invoke_command')
        end
      end

      context 'with a custom agent whose selection contains no claim-eligible tool' do
        let(:ai_catalog_item_version_id) { 42 }
        let(:built_in_tool_ids) { [] }
        let(:mcp_tools) { %w[save_note invoke_command] }

        it 'contributes no gitlab names rather than falling back to the full list' do
          expect(service.preapproved_tool_names).to contain_exactly('orbit_invoke_command')
        end
      end

      context 'when the gitlab MCP server is not enabled for the definition' do
        let(:workflow_definition) { 'software_development' }

        it 'returns only the prefixed orbit tool names' do
          expect(service.preapproved_tool_names).to match_array(prefixed_orbit_tools)
        end
      end
    end

    context 'when orbit is not enabled' do
      before do
        stub_ee_application_setting(orbit_dap_enabled_by_default: false)
      end

      it 'returns only the gitlab claim tools' do
        expect(service.preapproved_tool_names).to match_array(gitlab_claim_tools)
      end
    end

    context 'when neither orbit nor the gitlab MCP server is enabled' do
      let(:workflow_definition) { 'software_development' }

      before do
        stub_ee_application_setting(orbit_dap_enabled_by_default: false)
      end

      it 'returns empty array' do
        expect(service.preapproved_tool_names).to eq([])
      end
    end

    context 'when mcp_client feature flag is disabled' do
      before do
        stub_feature_flags(mcp_client: false)
      end

      context 'when orbit is enabled' do
        before do
          user.user_preference.update!(orbit_settings: { 'enabled' => true })
        end

        it 'returns only the prefixed orbit tool names' do
          expect(service.preapproved_tool_names).to match_array(prefixed_orbit_tools)
        end
      end

      context 'when orbit is not enabled' do
        before do
          stub_ee_application_setting(orbit_dap_enabled_by_default: false)
        end

        it 'returns empty array' do
          expect(service.preapproved_tool_names).to eq([])
        end
      end
    end
  end

  describe 'orbit MCP server' do
    before do
      user.user_preference.update!(orbit_settings: { 'enabled' => true })
    end

    context 'with agentic chat workflow' do
      let(:workflow_definition) { 'chat' }

      it 'includes orbit server with tools and trusted flag' do
        result = service.execute

        expect(result).to have_key(:orbit)
        expect(result[:orbit]).not_to have_key(:Tools)
        expect(result[:orbit][:PreApprovedTools]).to eq(orbit_default_tools)
        expect(result[:orbit][:Trusted]).to be(true)
        expect(result[:orbit][:Headers][:Authorization]).to eq("Bearer #{gitlab_token}")
      end
    end

    context 'with a non-chat foundational agent' do
      let(:workflow_definition) { 'security_analyst_agent/v1' }

      it 'includes orbit server' do
        result = service.execute

        expect(result).to have_key(:orbit)
      end
    end

    context 'with a custom agent that has selected only removed legacy orbit tools' do
      let(:workflow_definition) { 'chat' }
      let(:ai_catalog_item_version_id) { 42 }
      let(:mcp_tools) { %w[query_graph get_graph_schema] }

      it 'does not include orbit server' do
        result = service.execute

        expect(result).not_to have_key(:orbit)
      end
    end

    context 'with a custom agent that has selected legacy and command orbit tools' do
      let(:workflow_definition) { 'chat' }
      let(:ai_catalog_item_version_id) { 42 }
      let(:mcp_tools) { %w[query_graph get_graph_schema invoke_command] }

      it 'injects only the command selected tools' do
        result = service.execute

        expect(result[:orbit][:Tools]).to match_array(%w[invoke_command])
        expect(result[:orbit][:PreApprovedTools]).to match_array(%w[invoke_command])
      end
    end

    context 'with the Duo Code Review workflow' do
      where(:workflow_definition) { %w[code_review/v1 code_review/v2] }

      with_them do
        it 'does not include orbit server' do
          result = service.execute

          expect(result).not_to have_key(:orbit)
        end

        context 'when ai_catalog_item_version_id is present and agent has orbit tools' do
          let(:ai_catalog_item_version_id) { 42 }
          let(:built_in_tool_ids) { [17] }
          let(:mcp_tools) { %w[invoke_command] }

          it 'still does not include orbit server' do
            result = service.execute

            expect(result).not_to have_key(:orbit)
          end
        end
      end
    end

    context 'with orbit agent workflow' do
      let(:workflow_definition) { 'orbit_agent/v1' }

      it 'includes orbit server with tools and trusted flag' do
        result = service.execute

        expect(result).to have_key(:orbit)
        expect(result[:orbit][:PreApprovedTools]).to eq(orbit_default_tools)
        expect(result[:orbit][:Trusted]).to be(true)
        expect(result[:orbit][:Headers][:Authorization]).to eq("Bearer #{gitlab_token}")
      end
    end

    context 'with a custom agent that has explicit tools configured' do
      let(:workflow_definition) { 'chat' }
      let(:ai_catalog_item_version_id) { 42 }
      let(:built_in_tool_ids) { [17, 6] }

      it 'does not inject orbit server' do
        result = service.execute

        expect(result).not_to have_key(:orbit)
      end

      it 'still includes the gitlab server with the agent tools' do
        result = service.execute

        expect(result).to have_key(:gitlab)
        expect(result[:gitlab][:Tools]).to include('get_issue', 'create_issue')
      end
    end

    context 'with a custom agent that has only non-orbit MCP tools configured' do
      let(:workflow_definition) { 'chat' }
      let(:ai_catalog_item_version_id) { 42 }
      let(:mcp_tools) { %w[search save_note] }

      it 'does not inject orbit server' do
        result = service.execute

        expect(result).not_to have_key(:orbit)
      end
    end

    context 'with a custom agent that has orbit MCP tools selected' do
      let(:workflow_definition) { 'chat' }
      let(:ai_catalog_item_version_id) { 42 }
      let(:mcp_tools) { %w[list_commands invoke_command] }

      it 'includes orbit server' do
        result = service.execute

        expect(result).to have_key(:orbit)
      end

      it 'restricts Tools and PreApprovedTools to selected orbit tools' do
        result = service.execute

        expect(result[:orbit][:Tools]).to match_array(%w[list_commands invoke_command])
        expect(result[:orbit][:PreApprovedTools]).to match_array(%w[list_commands invoke_command])
      end

      it 'marks the server as trusted' do
        result = service.execute

        expect(result[:orbit][:Trusted]).to be(true)
      end
    end

    context 'with a custom agent that has mixed orbit and non-orbit MCP tools' do
      let(:workflow_definition) { 'chat' }
      let(:ai_catalog_item_version_id) { 42 }
      let(:mcp_tools) { %w[invoke_command search save_note] }

      it 'includes orbit server with only orbit tools' do
        result = service.execute

        expect(result[:orbit][:Tools]).to match_array(%w[invoke_command])
        expect(result[:orbit][:PreApprovedTools]).to match_array(%w[invoke_command])
      end

      it 'includes gitlab server with non-orbit tools' do
        result = service.execute

        expect(result).to have_key(:gitlab)
        expect(result[:gitlab][:Tools]).to include('search', 'save_note')
        expect(result[:gitlab][:Tools]).not_to include('invoke_command')
      end
    end

    context 'with a catalog item version but no tools (falls back to default chat)' do
      let(:workflow_definition) { 'chat' }
      let(:ai_catalog_item_version_id) { 42 }
      let(:built_in_tool_ids) { [] }
      let(:mcp_tools) { [] }

      it 'includes orbit server with full tool set and no Tools key' do
        result = service.execute

        expect(result).to have_key(:orbit)
        expect(result[:orbit]).not_to have_key(:Tools)
        expect(result[:orbit][:PreApprovedTools]).to eq(orbit_default_tools)
      end
    end

    context 'when the Knowledge Graph service is not configured on the instance' do
      before do
        stub_config(knowledge_graph: { 'enabled' => false })
      end

      it 'does not inject orbit tools' do
        result = service.execute

        expect(result).not_to have_key(:orbit)
      end
    end

    context 'with Orbit user preferences' do
      context 'when Orbit in Duo is off for the user' do
        before do
          stub_ee_application_setting(orbit_dap_enabled_by_default: false)
        end

        [nil, 'chat', 'orbit_agent/v1', 'security_analyst_agent/v1'].each do |definition|
          context "with workflow #{definition.inspect}" do
            let(:workflow_definition) { definition }

            it 'does not include orbit server' do
              expect(service.execute).not_to have_key(:orbit)
            end
          end
        end
      end

      context 'when Orbit in Duo is on but the service is not configured' do
        before do
          stub_config(knowledge_graph: { 'enabled' => false })
        end

        it 'does not include orbit server' do
          expect(service.execute).not_to have_key(:orbit)
        end
      end

      context 'on GitLab.com without a participating namespace', :saas_gitlab_com_subscriptions do
        let!(:orbit_promo_add_on) { nil }

        it 'does not include orbit server' do
          expect(service.execute).not_to have_key(:orbit)
        end
      end

      context 'with granular subsettings' do
        context 'when only orbit_agent_enabled is true' do
          before do
            user.user_preference.update!(orbit_settings: {
              'orbit_agent_enabled' => true,
              'orbit_agentic_chat_enabled' => false,
              'orbit_other_foundational_agents_enabled' => false
            })
          end

          context 'with the orbit agent workflow' do
            let(:workflow_definition) { 'orbit_agent/v1' }

            it 'includes the orbit server' do
              expect(service.execute).to have_key(:orbit)
            end
          end

          context 'with the agentic chat workflow' do
            let(:workflow_definition) { 'chat' }

            it 'does not include the orbit server' do
              expect(service.execute).not_to have_key(:orbit)
            end
          end

          context 'with a non-chat foundational agent' do
            let(:workflow_definition) { 'security_analyst_agent/v1' }

            it 'does not include the orbit server' do
              expect(service.execute).not_to have_key(:orbit)
            end
          end
        end

        context 'when only orbit_agentic_chat_enabled is true' do
          before do
            user.user_preference.update!(orbit_settings: {
              'orbit_agent_enabled' => false,
              'orbit_agentic_chat_enabled' => true,
              'orbit_other_foundational_agents_enabled' => false
            })
          end

          context 'with the agentic chat workflow' do
            let(:workflow_definition) { 'chat' }

            it 'includes the orbit server' do
              expect(service.execute).to have_key(:orbit)
            end
          end

          context 'with the orbit agent workflow' do
            let(:workflow_definition) { 'orbit_agent/v1' }

            it 'does not include the orbit server' do
              expect(service.execute).not_to have_key(:orbit)
            end
          end

          context 'with a non-chat foundational agent' do
            let(:workflow_definition) { 'security_analyst_agent/v1' }

            it 'does not include the orbit server' do
              expect(service.execute).not_to have_key(:orbit)
            end
          end
        end

        context 'when only orbit_other_foundational_agents_enabled is true' do
          before do
            user.user_preference.update!(orbit_settings: {
              'orbit_agent_enabled' => false,
              'orbit_agentic_chat_enabled' => false,
              'orbit_other_foundational_agents_enabled' => true
            })
          end

          context 'with a non-chat foundational agent' do
            let(:workflow_definition) { 'security_analyst_agent/v1' }

            it 'includes the orbit server' do
              expect(service.execute).to have_key(:orbit)
            end
          end

          context 'with the agentic chat workflow' do
            let(:workflow_definition) { 'chat' }

            it 'does not include the orbit server' do
              expect(service.execute).not_to have_key(:orbit)
            end
          end

          context 'with the orbit agent workflow' do
            let(:workflow_definition) { 'orbit_agent/v1' }

            it 'does not include the orbit server' do
              expect(service.execute).not_to have_key(:orbit)
            end
          end
        end

        context 'when subsetting keys are absent' do
          before do
            user.user_preference.update!(orbit_settings: {})
          end

          [nil, 'chat', 'orbit_agent/v1', 'security_analyst_agent/v1'].each do |definition|
            context "with workflow #{definition.inspect}" do
              let(:workflow_definition) { definition }

              it 'includes the orbit server (subsettings default to true)' do
                expect(service.execute).to have_key(:orbit)
              end
            end
          end
        end

        context 'with a custom agent that has selected orbit tools' do
          let(:workflow_definition) { 'chat' }
          let(:ai_catalog_item_version_id) { 42 }
          let(:mcp_tools) { %w[list_commands invoke_command] }

          context 'when orbit_custom_agents_enabled is true (other subsettings off)' do
            before do
              user.user_preference.update!(orbit_settings: {
                'orbit_agent_enabled' => false,
                'orbit_agentic_chat_enabled' => false,
                'orbit_other_foundational_agents_enabled' => false,
                'orbit_custom_agents_enabled' => true
              })
            end

            it 'includes the orbit server for the custom agent' do
              expect(service.execute).to have_key(:orbit)
            end
          end

          context 'when orbit_custom_agents_enabled is false (other subsettings on)' do
            before do
              user.user_preference.update!(orbit_settings: {
                'orbit_agent_enabled' => true,
                'orbit_agentic_chat_enabled' => true,
                'orbit_other_foundational_agents_enabled' => true,
                'orbit_custom_agents_enabled' => false
              })
            end

            it 'does not include the orbit server for the custom agent' do
              expect(service.execute).not_to have_key(:orbit)
            end
          end
        end
      end
    end
  end

  describe 'constants' do
    it 'defines ORBIT_PREAPPROVED_TOOLS from trusted Orbit tools' do
      expect(described_class::ORBIT_PREAPPROVED_TOOLS).to eq(
        ::API::Orbit::McpHandlers::ToolCatalog::COMMAND_TOOL_NAMES
      )
    end
  end
end
