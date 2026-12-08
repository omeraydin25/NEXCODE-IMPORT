# frozen_string_literal: true

require "spec_helper"

RSpec.describe API::Mcp::Handlers::ListTools, feature_category: :mcp_server do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:user) { create(:user) }
  let_it_be(:access_token) { create(:oauth_access_token, user: user, scopes: [:mcp]) }
  let_it_be(:gitlab_credits) { create(:gitlab_subscription_add_on_purchase, :gitlab_credits, :self_managed) }

  before do
    stub_application_setting(instance_level_ai_beta_features_enabled: true, duo_features_enabled: true)
    stub_ee_application_setting(elasticsearch_search: true)
    allow(::Search::Zoekt).to receive(:search_enabled?).and_return(true)

    manager = ObjectSpace.each_object(Mcp::Tools::Manager).first
    manager.instance_variable_set(:@mcp_routes, nil)
    manager.instance_variable_set(:@tools, nil)
    manager.instance_variable_set(:@api_tools, nil)
    manager.instance_variable_set(:@aggregated_api_tools, nil)
  end

  describe 'POST /mcp with tools/list method' do
    let(:params) do
      {
        jsonrpc: '2.0',
        method: 'tools/list',
        id: '1'
      }
    end

    def post_list_tools
      post api('/mcp', user, oauth_access_token: access_token), params: params
    end

    it 'returns success' do
      post_list_tools

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['jsonrpc']).to eq(params[:jsonrpc])
      expect(json_response['id']).to eq(params[:id])
      expect(json_response.keys).to include('result')
    end

    it 'returns tools' do
      post_list_tools

      expect(json_response['result']['tools']).to be_present
    end

    it 'registers and surfaces every MCP tool defined in the codebase', :eager_load, :aggregate_failures do
      defined_tools = Mcp::Tools::Base::BaseService.descendants
        .reject { |klass| klass.superclass == Mcp::Tools::Base::BaseService }

      expect(defined_tools).not_to be_empty, 'No MCP tool services were discovered'

      surfaced_tools = Mcp::Tools::Manager.new.list_tools.values.map(&:class)

      unregistered = defined_tools - surfaced_tools

      expect(unregistered).to be_empty,
        "Tool services defined but not registered in Mcp::Tools::Manager: #{unregistered.map(&:name).join(', ')}"
    end

    it 'locks each tool to its publicly-contracted annotations', :aggregate_failures do
      stub_licensed_features(security_dashboard: true, security_scan_profiles: true)

      post api('/mcp', user, oauth_access_token: access_token),
        params: params,
        headers: { 'X-Gitlab-Enabled-Mcp-Server-Toolsets' => 'all' }

      expected_annotations = {
        # write, non-destructive
        'add_branch' => { 'title' => 'Create branch', 'readOnlyHint' => false, 'destructiveHint' => false,
                          'idempotentHint' => true, 'openWorldHint' => true },
        'fork_repository' => { 'title' => 'Fork project', 'readOnlyHint' => false, 'destructiveHint' => false,
                               'idempotentHint' => false, 'openWorldHint' => false },
        'link_work_items' => { 'title' => 'Link work items', 'readOnlyHint' => false, 'destructiveHint' => false,
                               'idempotentHint' => true, 'openWorldHint' => false },
        'save_project' => { 'title' => 'Create project', 'readOnlyHint' => false, 'destructiveHint' => false,
                            'idempotentHint' => false, 'openWorldHint' => true },
        # write, destructive
        'accept_merge_request' => { 'title' => 'Merge merge request', 'readOnlyHint' => false,
                                    'destructiveHint' => true, 'idempotentHint' => true, 'openWorldHint' => true },
        'add_commit' => { 'title' => 'Create commit', 'readOnlyHint' => false, 'destructiveHint' => true,
                          'idempotentHint' => false, 'openWorldHint' => true },
        'apply_suggestion' => { 'title' => 'Apply suggestion', 'readOnlyHint' => false,
                                'destructiveHint' => true, 'idempotentHint' => false, 'openWorldHint' => true },
        'attach_scan_profile' => { 'title' => 'Attach security scan profile', 'destructiveHint' => true,
                                   'readOnlyHint' => false, 'idempotentHint' => true, 'openWorldHint' => false },
        'delete_pipeline' => { 'title' => 'Delete pipeline', 'readOnlyHint' => false,
                               'destructiveHint' => true, 'idempotentHint' => false, 'openWorldHint' => true },
        'save_merge_request' => { 'title' => 'Create or update merge request', 'readOnlyHint' => false,
                                  'destructiveHint' => true, 'idempotentHint' => false, 'openWorldHint' => true },
        'save_merge_request_review' => { 'title' => 'Comment on or review merge request', 'readOnlyHint' => false,
                                         'destructiveHint' => true, 'idempotentHint' => false,
                                         'openWorldHint' => true },
        'save_note' => { 'title' => 'Add comment', 'readOnlyHint' => false, 'destructiveHint' => true,
                         'idempotentHint' => false, 'openWorldHint' => false },
        'save_pipeline' => { 'title' => 'Run or update pipeline', 'readOnlyHint' => false, 'destructiveHint' => true,
                             'idempotentHint' => false, 'openWorldHint' => true },
        'save_pipeline_job' => { 'title' => 'Play job', 'readOnlyHint' => false, 'destructiveHint' => true,
                                 'idempotentHint' => false, 'openWorldHint' => true },
        'save_user_memory' => { 'title' => 'Save user memory', 'readOnlyHint' => false, 'destructiveHint' => true,
                                'idempotentHint' => true, 'openWorldHint' => false },
        'save_vulnerability' => { 'title' => 'Update vulnerability', 'readOnlyHint' => false,
                                  'destructiveHint' => true, 'idempotentHint' => false, 'openWorldHint' => false },
        'save_todo' => { 'title' => 'Update to-do item', 'readOnlyHint' => false, 'destructiveHint' => true,
                         'idempotentHint' => true, 'openWorldHint' => false },
        'save_work_item' => { 'title' => 'Create or update work item', 'readOnlyHint' => false,
                              'destructiveHint' => true, 'idempotentHint' => false, 'openWorldHint' => false },
        'send_duo_session_input' => { 'title' => 'Send input to Duo session', 'readOnlyHint' => false,
                                      'destructiveHint' => true, 'idempotentHint' => false, 'openWorldHint' => true },
        'start_duo_session' => { 'title' => 'Start Duo session', 'readOnlyHint' => false, 'destructiveHint' => true,
                                 'idempotentHint' => false, 'openWorldHint' => true },
        # read-only
        'get_artifact_file' => { 'title' => 'Get job artifact file', 'readOnlyHint' => true, 'idempotentHint' => true,
                                 'openWorldHint' => false },
        'get_commit' => { 'title' => 'Get commit', 'readOnlyHint' => true, 'idempotentHint' => true,
                          'openWorldHint' => false },
        'get_duo_session' => { 'title' => 'Get Duo session', 'readOnlyHint' => true, 'idempotentHint' => true,
                               'openWorldHint' => false },
        'get_job' => { 'title' => 'Get job', 'readOnlyHint' => true, 'idempotentHint' => true,
                       'openWorldHint' => false },
        'get_user_memory' => { 'title' => 'Get user memory', 'readOnlyHint' => true, 'idempotentHint' => true,
                               'openWorldHint' => false },
        'get_mcp_server_version' => { 'title' => 'Get MCP server version', 'readOnlyHint' => true,
                                      'idempotentHint' => true, 'openWorldHint' => false },
        'get_merge_request' => { 'title' => 'Get merge request', 'readOnlyHint' => true, 'idempotentHint' => true,
                                 'openWorldHint' => false },
        'get_pages_content' => { 'title' => 'Get Pages content', 'readOnlyHint' => true, 'idempotentHint' => true,
                                 'openWorldHint' => false },
        'get_pipeline' => { 'title' => 'Get pipeline', 'readOnlyHint' => true, 'idempotentHint' => true,
                            'openWorldHint' => false },
        'get_project' => { 'title' => 'Get project', 'readOnlyHint' => true, 'idempotentHint' => true,
                           'openWorldHint' => false },
        'get_repository_file' => { 'title' => 'Get repository file', 'readOnlyHint' => true, 'idempotentHint' => true,
                                   'openWorldHint' => false },
        'get_saved_view_work_items' => { 'title' => 'Get work items in saved view', 'readOnlyHint' => true,
                                         'idempotentHint' => true, 'openWorldHint' => false },
        'get_user' => { 'title' => 'Get user', 'readOnlyHint' => true, 'idempotentHint' => true,
                        'openWorldHint' => false },
        'get_vulnerability' => { 'title' => 'Get vulnerability', 'readOnlyHint' => true, 'idempotentHint' => true,
                                 'openWorldHint' => false },
        'get_wiki_page' => { 'title' => 'Get wiki page', 'readOnlyHint' => true, 'idempotentHint' => true,
                             'openWorldHint' => false },
        'get_work_item' => { 'title' => 'Get work item', 'readOnlyHint' => true, 'idempotentHint' => true,
                             'openWorldHint' => false },
        'get_work_item_types' => { 'title' => 'Get work item types', 'readOnlyHint' => true, 'idempotentHint' => true,
                                   'openWorldHint' => false },
        'list_branches' => { 'title' => 'List branches', 'readOnlyHint' => true, 'idempotentHint' => true,
                             'openWorldHint' => false },
        'list_commits' => { 'title' => 'List commits', 'readOnlyHint' => true, 'idempotentHint' => true,
                            'openWorldHint' => false },
        'list_duo_agents_and_flows' => { 'title' => 'List Duo agents and flows', 'readOnlyHint' => true,
                                         'idempotentHint' => true, 'openWorldHint' => false },
        'list_duo_sessions' => { 'title' => 'List Duo sessions', 'readOnlyHint' => true, 'idempotentHint' => true,
                                 'openWorldHint' => false },
        'list_groups' => { 'title' => 'List groups', 'readOnlyHint' => true, 'idempotentHint' => true,
                           'openWorldHint' => false },
        'list_merge_requests' => { 'title' => 'List merge requests', 'readOnlyHint' => true, 'idempotentHint' => true,
                                   'openWorldHint' => false },
        'list_milestones' => { 'title' => 'List milestones', 'readOnlyHint' => true, 'idempotentHint' => true,
                               'openWorldHint' => false },
        'list_project_members' => { 'title' => 'List project members', 'readOnlyHint' => true, 'idempotentHint' => true,
                                    'openWorldHint' => false },
        'list_pipeline_schedules' => { 'title' => 'List pipeline schedules', 'readOnlyHint' => true,
                                       'idempotentHint' => true, 'openWorldHint' => false },
        'list_pipelines' => { 'title' => 'List pipelines', 'readOnlyHint' => true, 'idempotentHint' => true,
                              'openWorldHint' => false },
        'list_projects' => { 'title' => 'List projects', 'readOnlyHint' => true, 'idempotentHint' => true,
                             'openWorldHint' => false },
        'list_releases' => { 'title' => 'List releases', 'readOnlyHint' => true, 'idempotentHint' => true,
                             'openWorldHint' => false },
        'list_repository_tree' => { 'title' => 'List repository tree', 'readOnlyHint' => true, 'idempotentHint' => true,
                                    'openWorldHint' => false },
        'list_tags' => { 'title' => 'List tags', 'readOnlyHint' => true, 'idempotentHint' => true,
                         'openWorldHint' => false },
        'list_user_events' => { 'title' => 'List user events', 'readOnlyHint' => true, 'idempotentHint' => true,
                                'openWorldHint' => false },
        'list_todos' => { 'title' => 'List to-do items', 'readOnlyHint' => true, 'idempotentHint' => true,
                          'openWorldHint' => false },
        'list_vulnerabilities' => { 'title' => 'List vulnerabilities', 'readOnlyHint' => true, 'idempotentHint' => true,
                                    'openWorldHint' => false },
        'list_work_item_saved_views' => { 'title' => 'List work item saved views', 'readOnlyHint' => true,
                                          'idempotentHint' => true, 'openWorldHint' => false },
        'list_work_items' => { 'title' => 'List work items', 'readOnlyHint' => true, 'idempotentHint' => true,
                               'openWorldHint' => false },
        'search' => { 'title' => 'Search GitLab', 'readOnlyHint' => true, 'idempotentHint' => true,
                      'openWorldHint' => false },
        'search_labels' => { 'title' => 'Search labels', 'readOnlyHint' => true, 'idempotentHint' => true,
                             'openWorldHint' => false },
        'semantic_search' => { 'title' => 'Semantic search', 'readOnlyHint' => true, 'idempotentHint' => true,
                               'openWorldHint' => false },
        'list_wiki_pages' => { 'title' => 'List wiki pages', 'readOnlyHint' => true, 'idempotentHint' => true,
                               'openWorldHint' => false },
        'get_group' => { 'title' => 'Get group', 'readOnlyHint' => true, 'idempotentHint' => true,
                         'openWorldHint' => false },
        'validate_ci_file' => { 'title' => 'Validate CI file', 'readOnlyHint' => true, 'idempotentHint' => true,
                                'openWorldHint' => false }
      }

      actual_annotations = json_response['result']['tools'].to_h { |tool| [tool['name'], tool['annotations']] }

      expect(actual_annotations).to eq(expected_annotations)
    end

    context 'with the code_security tools' do
      let(:vulnerability_tools) { %w[get_vulnerability list_vulnerabilities save_vulnerability] }
      let(:security_tools) { [*vulnerability_tools, 'attach_scan_profile'] }

      named_tools = %w[get_vulnerability list_vulnerabilities save_vulnerability attach_scan_profile].join(',')

      where(:header, :value) do
        'X-Gitlab-Enabled-Mcp-Server-Toolsets' | 'code_security'
        'X-Gitlab-Enabled-Mcp-Server-Toolsets' | 'all'
        'X-Gitlab-Enabled-Mcp-Server-Tools'    | named_tools
      end

      with_them do
        def listed_tool_names
          post api('/mcp', user, oauth_access_token: access_token), params: params, headers: { header => value }
          json_response['result']['tools'].pluck('name')
        end

        it 'lists the tools when the license includes them' do
          stub_licensed_features(security_dashboard: true, security_scan_profiles: true)

          expect(listed_tool_names).to include(*security_tools)
        end

        it 'does not list a tool when the license does not include its feature', :aggregate_failures do
          stub_licensed_features(security_dashboard: false, security_scan_profiles: true)

          names = listed_tool_names

          expect(names).to include('attach_scan_profile')
          expect(names).not_to include(*vulnerability_tools)
        end
      end
    end

    context 'with the duo_agent_platform toolset' do
      let(:dap_tools) do
        %w[get_duo_session list_duo_agents_and_flows list_duo_sessions send_duo_session_input start_duo_session]
      end

      where(:toolsets_header) { [nil, 'duo_agent_platform', 'all'] }

      with_them do
        let(:headers) { toolsets_header ? { 'X-Gitlab-Enabled-Mcp-Server-Toolsets' => toolsets_header } : {} }

        def listed_tool_names
          post api('/mcp', user, oauth_access_token: access_token), params: params, headers: headers
          json_response['result']['tools'].pluck('name')
        end

        it 'lists the tools when Duo Agent Platform is available for the user' do
          expect(listed_tool_names).to include(*dap_tools)
        end

        it 'does not list the tools when Duo Agent Platform is not available for the user' do
          stub_application_setting(duo_features_enabled: false, lock_duo_features_enabled: true)

          expect(listed_tool_names).not_to include(*dap_tools)
        end
      end
    end

    context 'with the user memory tools' do
      let(:memory_tools) { %w[get_user_memory save_user_memory] }

      def listed_tool_names
        post api('/mcp', user, oauth_access_token: access_token), params: params,
          headers: { 'X-Gitlab-Enabled-Mcp-Server-Toolsets' => 'duo_agent_platform' }
        json_response['result']['tools'].pluck('name')
      end

      it 'lists the tools when duo_user_memory is enabled for the user' do
        expect(listed_tool_names).to include(*memory_tools)
      end

      it 'does not list the tools when duo_user_memory is disabled' do
        stub_feature_flags(duo_user_memory: false)

        expect(listed_tool_names).not_to include(*memory_tools)
      end

      it 'does not list the tools when Duo Agent Platform is not available for the user' do
        stub_application_setting(duo_features_enabled: false, lock_duo_features_enabled: true)

        expect(listed_tool_names).not_to include(*memory_tools)
      end
    end

    context 'when tool rules govern the caller' do
      let_it_be(:governing_group) { create(:group, developers: user) }

      let(:governed_tool) { 'get_pipeline' }
      let(:listed_control_tool) { 'search_labels' }

      before do
        User.find(user.id).user_preference.update!(duo_default_namespace_id: governing_group.id)
        stub_feature_flags(duo_mcp_server_governance_rule_enforcement: governing_group)
      end

      def listed_tools
        post_list_tools

        json_response['result']['tools']
      end

      context 'when a tool is denied' do
        before do
          create(:ai_tool_rule, namespace: governing_group, tool_name: governed_tool, local_access: :deny)
        end

        it 'leaves it out of the advertised toolset', :aggregate_failures do
          names = listed_tools.pluck('name')

          expect(names).not_to include(governed_tool)
          expect(names).to include(listed_control_tool)
        end
      end

      context 'when the local column denies a tool and the web column allows it' do
        let_it_be(:chat_project) { create(:project, group: governing_group) }
        let_it_be(:auth_response) do
          Ai::UserAuthorizable::Response.new(allowed?: true, namespace_ids: [governing_group.id])
        end

        let(:workflow) do
          create(:duo_workflows_workflow, :agentic_chat, project: chat_project, user: user, environment: :web)
        end

        before do
          create(:ai_tool_rule, namespace: governing_group, tool_name: governed_tool,
            local_access: :deny, web_access: :allow)
          allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
          allow_any_instance_of(User).to receive(:allowed_to_use).and_return(auth_response) # rubocop:disable RSpec/AnyInstanceOf -- the API loads its own copy of the user
          chat_project.project_setting.update!(duo_features_enabled: true)
        end

        def listed_tool_names_for(token)
          post api('/mcp', user, oauth_access_token: token), params: params

          json_response['result']['tools'].pluck('name')
        end

        it 'lists the tool for a token bound to a web chat' do
          bound_token = create(:oauth_access_token, user: user, scopes: [:mcp, "duo_workflow:#{workflow.id}"])

          expect(listed_tool_names_for(bound_token)).to include(governed_tool)
        end

        it 'leaves the tool out for a token with no workflow' do
          expect(listed_tool_names_for(access_token)).not_to include(governed_tool)
        end

        it 'leaves the tool out for a token bound to a workflow that no longer exists', :aggregate_failures do
          refused_token = create(:oauth_access_token, user: user,
            scopes: [:mcp, "duo_workflow:#{non_existing_record_id}"])

          names = listed_tool_names_for(refused_token)

          expect(names).not_to include(governed_tool, listed_control_tool)
        end
      end

      context 'when a tool resolves to ask' do
        before do
          create(:ai_tool_rule, namespace: governing_group, tool_name: governed_tool, local_access: :ask)
        end

        it 'advertises it with the interaction annotation alongside its toolset', :aggregate_failures do
          tools = listed_tools
          entry = tools.find { |tool| tool['name'] == governed_tool }
          control = tools.find { |tool| tool['name'] == listed_control_tool }

          expect(entry['_meta']).to eq(
            'com.gitlab/toolset' => 'ci', 'com.gitlab/version' => '0.1.0', 'anthropic/requiresUserInteraction' => true
          )
          expect(control['_meta']).to eq({ 'com.gitlab/toolset' => 'core', 'com.gitlab/version' => '0.2.0' })
        end
      end

      context 'when the client names a group or project in another top-level group' do
        let_it_be(:named_group) { create(:group, developers: user) }
        let_it_be(:named_project) { create(:project, group: named_group) }

        before do
          stub_feature_flags(duo_mcp_server_governance_rule_enforcement: [governing_group, named_group])
        end

        def listed_tool_names_in(namespace_id)
          post api('/mcp', user, oauth_access_token: access_token),
            params: params,
            headers: { 'X-Gitlab-Namespace-Id' => namespace_id }

          json_response['result']['tools'].pluck('name')
        end

        context 'when the group denies a tool' do
          before do
            create(:ai_tool_rule, namespace: named_group, tool_name: governed_tool, local_access: :deny)
          end

          where(:namespace_id) do
            [
              lazy { named_group.id.to_s },
              lazy { named_group.full_path }
            ]
          end

          with_them do
            it 'leaves the tool out', :aggregate_failures do
              names = listed_tool_names_in(namespace_id)

              expect(names).not_to include(governed_tool)
              expect(names).to include(listed_control_tool)
            end
          end

          it 'lists the tool when the client names nothing' do
            expect(listed_tools.pluck('name')).to include(governed_tool)
          end

          context 'when the caller cannot use what the header names' do
            before do
              create(:ai_tool_rule, namespace: governing_group, tool_name: listed_control_tool, local_access: :deny)
            end

            where(:namespace_id) do
              [
                'does-not/exist',
                lazy { create(:group, :private).id.to_s },
                lazy { create(:project, :private).full_path },
                lazy { create(:user_namespace).full_path }
              ]
            end

            with_them do
              it 'falls back to the default namespace and logs a warning', :aggregate_failures do
                logger = Gitlab::Mcp::Logger.build
                allow(Gitlab::Mcp::Logger).to receive(:build).and_return(logger)
                expect(logger).to receive(:warn).with(
                  message: 'MCP namespace not found or inaccessible, using the default namespace',
                  namespace_id: namespace_id
                )

                names = listed_tool_names_in(namespace_id)

                expect(response).to have_gitlab_http_status(:ok)
                expect(names).to include(governed_tool)
                expect(names).not_to include(listed_control_tool)
              end
            end
          end

          context 'when governance is off everywhere' do
            before do
              stub_feature_flags(duo_mcp_server_governance_rule_enforcement: false)
            end

            it 'does not look up the header' do
              logger = Gitlab::Mcp::Logger.build
              allow(Gitlab::Mcp::Logger).to receive(:build).and_return(logger)
              expect(logger).not_to receive(:warn)

              expect(listed_tool_names_in('does-not/exist')).to include(governed_tool)
            end
          end
        end

        context 'when a project rule denies a tool' do
          before do
            create(:ai_tool_rule, namespace: named_group, project: named_project, tool_name: governed_tool,
              local_access: :deny)
          end

          where(:namespace_id) do
            [
              lazy { named_project.full_path },
              lazy { named_project.project_namespace_id.to_s }
            ]
          end

          with_them do
            it 'leaves the tool out for that project' do
              expect(listed_tool_names_in(namespace_id)).not_to include(governed_tool)
            end
          end

          it "lists the tool for the project's group" do
            expect(listed_tool_names_in(named_group.full_path)).to include(governed_tool)
          end
        end
      end
    end
  end
end
