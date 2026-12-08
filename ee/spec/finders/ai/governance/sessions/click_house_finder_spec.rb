# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Governance::Sessions::ClickHouseFinder, :click_house, feature_category: :compliance_management do
  let_it_be(:group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:subgroup_project) { create(:project, group: subgroup) }
  let_it_be(:other_project) { create(:project) }
  let_it_be(:user) { create(:user) }
  let_it_be(:other_user) { create(:user) }
  let_it_be(:reference_time) { Time.current.change(usec: 0) }

  let_it_be(:member_role) { create(:member_role, :guest, :read_agent_artifacts, namespace: group) }
  let_it_be(:membership) { create(:group_member, :guest, member_role: member_role, user: user, group: group) }

  let(:project_session) do
    session_row(id: 1, namespace: project.project_namespace, project: project, user: user,
      flow_type: 'chat', trigger_event_type: :mention, session_started_at: reference_time - 3.hours)
  end

  let(:subgroup_project_session) do
    session_row(id: 2, namespace: subgroup_project.project_namespace, project: subgroup_project, user: other_user,
      source: :claude_code_compliance_api, flow_type: 'claude_code', session_started_at: reference_time - 2.hours)
  end

  let(:subgroup_namespace_session) do
    session_row(id: 3, namespace: subgroup, user: user, source: :claude_code_glab, agent_type: 'claude-code',
      session_started_at: reference_time - 1.hour)
  end

  let(:group_namespace_session) do
    session_row(id: 4, namespace: group, user: other_user, flow_type: 'software_development/v1',
      trigger_event_type: :assign, session_started_at: reference_time - 1.hour)
  end

  let(:outside_session) do
    session_row(id: 5, namespace: other_project.project_namespace, project: other_project, user: user,
      session_started_at: reference_time)
  end

  let(:namespace) { group }
  let(:current_user) { user }
  let(:params) { {} }

  subject(:result_ids) do
    query = described_class.new(current_user: current_user, namespace: namespace, params: params).execute

    ClickHouse::Client.select(query.to_sql, :main).pluck('id')
  end

  before do
    stub_licensed_features(
      custom_roles: true,
      project_level_compliance_dashboard: true,
      group_level_compliance_dashboard: true
    )

    insert_sessions(project_session, subgroup_project_session, subgroup_namespace_session, group_namespace_session,
      outside_session)
  end

  describe '#execute' do
    it 'returns sessions in the group and its descendants, newest first, ties broken by id' do
      expect(result_ids).to eq([4, 3, 2, 1])
    end

    context 'when the namespace is a project namespace' do
      let(:namespace) { project.project_namespace }

      it 'returns only the sessions of that project' do
        expect(result_ids).to eq([1])
      end
    end

    context 'when the user cannot read agent artifacts' do
      let(:current_user) { create(:user) }

      it 'returns nothing' do
        expect(result_ids).to be_empty
      end
    end

    context 'when a row has several replicated versions' do
      before do
        insert_sessions(project_session.merge(flow_type: 'software_development',
          _siphon_replicated_at: reference_time + 1.minute))
      end

      it 'uses the latest version', :aggregate_failures do
        expect(result_ids).to eq([4, 3, 2, 1])
        expect(described_class.new(current_user: user, namespace: group, params: { flow_type: 'chat' }).execute)
          .to satisfy { |query| ClickHouse::Client.select(query.to_sql, :main).empty? }
      end
    end

    context 'when the latest version of a row is deleted' do
      before do
        insert_sessions(project_session.merge(_siphon_deleted: true, _siphon_replicated_at: reference_time + 1.minute))
      end

      it 'excludes the row' do
        expect(result_ids).to eq([4, 3, 2])
      end
    end

    describe 'filters' do
      using RSpec::Parameterized::TableSyntax

      where(:params, :expected_ids) do
        { agent_class: :internal_dap }                 | [4, 1]
        { agent_class: :external }                     | [3, 2]
        { agent_class: :all }                          | [4, 3, 2, 1]
        { flow_type: 'chat' }                          | [1]
        { not: { flow_type: 'chat' } }                 | [4, 3, 2]
        { flow_type: 'software_development' }          | [4]
        { flow_type: 'software_development/v1' }       | [4]
        { flow_type: 'software' }                      | []
        { not: { flow_type: 'software_development' } } | [3, 2, 1]
        { agent_type: 'claude-code' }                  | [3]
        { agent_type: 'codex' }                        | []
        { agent_type: '' }                             | [4, 3, 2, 1]
        { trigger_event_type: :mention }               | [1]
        { trigger_event_type: :none }                  | [3, 2]
        { trigger_event_type: :scheduled }             | []
        { not: { trigger_event_type: :mention } }      | [4, 3, 2]
        { not: { trigger_event_type: :none } }         | [4, 1]
        { user_id: 0 }                                 | []
        { project_path: 'does/not-exist' }             | []
        { not: { project_path: 'does/not-exist' } }    | [4, 3, 2, 1]
        { id: 2 }                                      | [2]
        { id: 5 }                                      | []
      end

      with_them do
        it 'returns the matching sessions in order' do
          expect(result_ids).to eq(expected_ids)
        end
      end

      context 'when filtering by tool name' do
        before do
          insert_tool_events(
            # Duo session 1 keys its events on its workflow.
            { workflow_id: 101, tool_name: 'read_file', namespace: project.project_namespace },
            # Duo session 4 keys its events on the session id, as events written since sessions moved do.
            { session_id: 4, tool_name: 'Grep', namespace: group },
            # External sessions 2 and 3 key theirs on the session id; the Compliance API sends `name`.
            { session_id: 2, event_name: 'ai_claude_tool_invoked', details: '{"name":"Bash"}',
              namespace: subgroup_project.project_namespace },
            { session_id: 3, tool_name: 'Bash', namespace: subgroup },
            # A failure is not a call.
            { workflow_id: 104, event_name: 'ai_tool_execution_failed', tool_name: 'Bash', namespace: group },
            # Outside the group, keyed to an in-group session, so only the events' own path scope drops it.
            { workflow_id: 101, tool_name: 'Edit', namespace: other_project.project_namespace },
            # Project session 1's call recorded under the group's path, so a project listing leaves it out.
            { workflow_id: 101, tool_name: 'Glob', namespace: group }
          )
        end

        where(:params, :expected_ids) do
          { tool_name: 'Bash' }                              | [3, 2]
          { tool_name: 'read_file' }                         | [1]
          { tool_name: 'Edit' }                              | []
          { tool_name: 'Glob' }                              | [1]
          { tool_name: 'Grep' }                              | [4]
          { tool_name: 'Glob', project_path: lazy { project.full_path } }      | []
          { tool_name: 'read_file', project_path: lazy { project.full_path } } | [1]
          { tool_name: 'Bash', agent_class: :internal_dap }  | []
          { tool_name: 'Bash', agent_class: :external }      | [3, 2]
        end

        with_them do
          it 'returns the sessions that called the tool' do
            expect(result_ids).to eq(expected_ids)
          end
        end

        context 'with a session start bound' do
          let(:window_start) { reference_time - 90.minutes }
          let(:params) { { tool_name: 'Bash', session_started_after: window_start } }

          it 'returns only the sessions that started inside it' do
            expect(result_ids).to eq([3])
          end

          context 'with an in-window session whose call is older than the bound less the clock skew' do
            before do
              insert_tool_events(
                { workflow_id: 104, tool_name: 'Bash', namespace: group, created_at: window_start - 2.days }
              )
            end

            it 'leaves it out' do
              expect(result_ids).to eq([3])
            end
          end

          # Event times come from the client, so a call can carry a time before its session started.
          context 'with an in-window session whose call is within the clock skew before the bound' do
            before do
              insert_tool_events(
                { workflow_id: 104, tool_name: 'Bash', namespace: group, created_at: window_start - 1.hour }
              )
            end

            it 'includes it' do
              expect(result_ids).to eq([4, 3])
            end
          end
        end

        context 'with a tool call window' do
          let(:window_start) { reference_time - 90.minutes }
          let(:params) { { tool_name: 'Bash', tool_called_after: window_start } }

          it 'returns the sessions that called the tool inside it, including one that started earlier' do
            expect(result_ids).to eq([3, 2])
          end

          context 'with a call just before the window' do
            before do
              insert_tool_events(
                { workflow_id: 104, tool_name: 'Bash', namespace: group, created_at: window_start - 1.hour }
              )
            end

            it 'leaves it out, as the card does' do
              expect(result_ids).to eq([3, 2])
            end
          end

          context 'with a window end' do
            let(:params) do
              { tool_name: 'Bash', tool_called_after: window_start,
                session_started_before: reference_time - 45.minutes }
            end

            before do
              insert_tool_events(
                { workflow_id: 104, tool_name: 'Bash', namespace: group, created_at: reference_time - 50.minutes }
              )
            end

            it 'leaves out sessions whose calls came after it, as the card does' do
              expect(result_ids).to eq([4])
            end
          end
        end

        context 'with an id and no session start bound' do
          before do
            insert_tool_events(
              { workflow_id: 104, tool_name: 'Bash', namespace: group, created_at: reference_time - 1.hour - 2.days }
            )
          end

          where(:params, :expected_ids) do
            { id: 3, tool_name: 'Bash' } | [3]
            # The call is older than the session's own start less the clock skew.
            { id: 4, tool_name: 'Bash' } | []
          end

          with_them do
            it 'bounds the calls by that session\'s start' do
              expect(result_ids).to eq(expected_ids)
            end
          end
        end

        # The MCP server serves `get_workitem_notes` for the catalog tool `get_work_item_notes`, and one
        # `save_work_item` for both `create_work_item` and `update_work_item`, as the real catalog does.
        context 'when Tool management folds other spellings into the name' do
          let(:served_tools) do
            {
              'save_work_item' => instance_double(Mcp::Tools::Base::BaseService, annotations: {}, unlisted?: false),
              'get_workitem_notes' => instance_double(Mcp::Tools::Base::BaseService, annotations: {}, unlisted?: false)
            }
          end

          let(:tool_aliases) do
            {
              'save_work_item' => %w[create_work_item update_work_item],
              'get_workitem_notes' => ['get_work_item_notes']
            }
          end

          before do
            manager = instance_double(::Mcp::Tools::Manager, list_tools: served_tools, governable_user_tools: {})
            allow(manager).to receive(:aliases_for) { |name| tool_aliases.fetch(name, []) }
            allow(::Mcp::Tools::Manager).to receive(:new).and_return(manager)

            insert_tool_events(
              { workflow_id: 101, tool_name: 'gitlab_save_work_item', namespace: project.project_namespace },
              { session_id: 3, tool_name: 'gitlab_get_workitem_notes', namespace: subgroup },
              { workflow_id: 104, tool_name: 'get_workitem_notes', namespace: group }
            )
          end

          where(:params, :expected_ids) do
            # The prefixed and the bare spelling both fold into the catalog name the card shows.
            { tool_name: 'get_work_item_notes' } | [4, 3]
            # Two rules share the spelling, so the card keeps it as its own row and neither rule claims it.
            { tool_name: 'create_work_item' }    | []
            { tool_name: 'gitlab_save_work_item' } | [1]
            # The card shows this spelling as get_work_item_notes, so no row has this name.
            { tool_name: 'get_workitem_notes' } | []
          end

          with_them do
            it 'matches exactly the sessions the Top tools row counted' do
              expect(result_ids).to eq(expected_ids)
            end
          end
        end
      end

      context 'when filtering by the name the Agents by type card gives a session with no type' do
        before do
          insert_sessions(
            session_row(id: 6, namespace: group, user: user, session_started_at: reference_time - 4.hours),
            # The MCP server stores `unknown` for a caller it can't identify.
            session_row(id: 7, namespace: group, user: user, source: :mcp, agent_type: 'unknown',
              session_started_at: reference_time - 5.hours),
            session_row(id: 8, namespace: group, user: user, flow_type: 'unknown',
              session_started_at: reference_time - 6.hours)
          )
        end

        where(:params, :expected_ids) do
          { agent_type: 'unknown', agent_class: :external }    | [2, 7]
          { flow_type: 'unknown', agent_class: :internal_dap } | [6, 8]
        end

        with_them do
          it 'returns the sessions with no agent or flow type, or that name, as the slice counts them' do
            expect(result_ids).to eq(expected_ids)
          end
        end
      end

      context 'when filtering by tool risk' do
        let(:params) { { tool_called_after: reference_time - 1.day }.merge(risk_params) }

        before do
          insert_sessions(
            session_row(id: 7, namespace: group, user: user, source: :claude_code_glab, agent_type: 'claude-code',
              session_started_at: reference_time - 5.hours),
            session_row(id: 8, namespace: group, user: user, source: :claude_code_glab, agent_type: 'gemini',
              session_started_at: reference_time - 6.hours),
            session_row(id: 9, namespace: group, user: user, source: :claude_code_glab,
              session_started_at: reference_time - 7.hours)
          )

          insert_tool_events(
            # Grep is not on Claude Code's reviewed list.
            { session_id: 7, tool_name: 'Grep', namespace: group },
            # An agent with no reviewed list, or none named, leaves every call it uploaded unclassified.
            { session_id: 8, tool_name: 'Bash', namespace: group },
            { session_id: 9, tool_name: 'Read', namespace: group },
            # Duo sessions keep the Tool management classification: get_issue is a read, run_command a destroy.
            { workflow_id: 101, tool_name: 'get_issue', namespace: project.project_namespace },
            { session_id: 4, tool_name: 'run_command', namespace: group },
            # Bash is a destroy when the GitLab CLI uploaded the Claude Code session...
            { session_id: 3, tool_name: 'Bash', namespace: subgroup },
            # ...but the Compliance API's tool names are not verified yet, so there it stays unclassified.
            { session_id: 2, event_name: 'ai_claude_tool_invoked', details: '{"name":"Bash"}',
              namespace: subgroup_project.project_namespace }
          )
        end

        where(:risk_params, :expected_ids) do
          { tool_risk: :destroy }                                          | [4, 3]
          { tool_risk: :read }                                             | [1]
          { tool_risk: :unclassified }                                     | [2, 7, 8, 9]
          { tool_risk: :unclassified, agent_class: :external }             | [2, 7, 8, 9]
          { tool_risk: :write }                                            | []
          { tool_risk: :destroy, agent_class: :external }                  | [3]
          { tool_risk: :read, project_path: lazy { project.full_path } }    | [1]
          { tool_risk: :destroy, project_path: lazy { project.full_path } } | []
          { tool_risk: :destroy, tool_called_after: lazy { reference_time - 10.minutes } } | []
        end

        with_them do
          it 'returns the sessions the tool calls by risk card counts under that risk' do
            expect(result_ids).to eq(expected_ids)
          end
        end

        context 'when no recorded tool name has that risk' do
          let(:risk_params) { { tool_risk: :write } }

          before do
            allow_next_instance_of(::Ai::Governance::ToolRisk) do |tool_risk|
              allow(tool_risk).to receive(:recorded_names).with(:write)
                .and_return({ named: [], by_agent: { 'claude-code' => [] } })
            end
          end

          it 'returns no sessions' do
            expect(result_ids).to be_empty
          end
        end
      end

      context 'when filtering by user' do
        let(:params) { { user_id: other_user.id } }

        it 'returns sessions triggered by the user' do
          expect(result_ids).to eq([4, 2])
        end
      end

      context 'when excluding a user' do
        let(:params) { { not: { user_id: other_user.id } } }

        it 'returns sessions triggered by anyone else' do
          expect(result_ids).to eq([3, 1])
        end
      end

      context 'when filtering by project path' do
        let(:params) { { project_path: subgroup_project.full_path } }

        it 'returns only that project\'s sessions' do
          expect(result_ids).to eq([2])
        end
      end

      context 'when filtering by project path with different casing than the stored path' do
        let(:params) { { project_path: subgroup_project.full_path.upcase } }

        it 'returns only that project\'s sessions' do
          expect(result_ids).to eq([2])
        end
      end

      context 'with a project path outside the namespace' do
        let(:params) { { project_path: other_project.full_path } }

        it 'returns nothing' do
          expect(result_ids).to be_empty
        end
      end

      context 'when excluding a project path' do
        let(:params) { { not: { project_path: project.full_path } } }

        it 'keeps namespace-scoped sessions' do
          expect(result_ids).to eq([4, 3, 2])
        end
      end

      context 'when excluding a project path with different casing than the stored path' do
        let(:params) { { not: { project_path: project.full_path.upcase } } }

        it 'keeps namespace-scoped sessions' do
          expect(result_ids).to eq([4, 3, 2])
        end
      end

      context 'when filtering by start time' do
        let(:params) do
          { session_started_after: reference_time - 2.hours, session_started_before: reference_time - 90.minutes }
        end

        it 'applies inclusive bounds' do
          expect(result_ids).to eq([2])
        end
      end
    end
  end

  def session_row( # rubocop:disable Metrics/ParameterLists -- one keyword per row column
    id:, namespace:, user:, session_started_at:, project: nil, source: :gitlab_duo, flow_type: nil,
    agent_type: nil, trigger_event_type: nil)
    {
      id: id,
      namespace_id: namespace.id,
      project_id: project&.id,
      user_id: user.id,
      # Distinct from the session id, so a filter that matched the wrong column would fail.
      workflow_id: source == :gitlab_duo ? id + 100 : nil,
      external_xid: source == :gitlab_duo ? nil : "xid-#{id}",
      source: Ai::Governance::Session.sources.fetch(source),
      flow_type: flow_type,
      agent_type: agent_type,
      trigger_event_type: trigger_event_type && Ai::FlowTrigger::EVENT_TYPES.fetch(trigger_event_type),
      created_at: session_started_at,
      updated_at: session_started_at,
      session_started_at: session_started_at,
      traversal_path: namespace.traversal_path(with_organization: true),
      _siphon_replicated_at: reference_time,
      _siphon_deleted: false
    }
  end

  def insert_sessions(*rows)
    expect(clickhouse_fixture(:siphon_ai_governance_sessions, rows)).to be(true)
  end

  def insert_tool_events(*rows)
    events = rows.map do |row|
      {
        id: SecureRandom.uuid,
        event_name: row.fetch(:event_name, 'ai_tool_invoked'),
        created_at: row.fetch(:created_at, reference_time - 30.minutes),
        workflow_id: row.fetch(:workflow_id, 0),
        ai_governance_session_id: row.fetch(:session_id, 0),
        details: row[:details] || %({"tool_name":"#{row[:tool_name]}"}),
        traversal_path: row[:namespace].traversal_path(with_organization: true)
      }
    end

    expect(clickhouse_fixture(:ai_audit_events, events)).to be(true)
  end
end
