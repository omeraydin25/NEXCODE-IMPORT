# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::ToolRules::ResolutionService, feature_category: :ai_agents do
  let_it_be_with_reload(:namespace) { create(:group) }

  let(:surface) { :web }
  let(:result) { service.execute }

  subject(:service) { described_class.new(namespace: namespace, surface: surface) }

  before do
    ::Ai::ToolRules::Registry.instance_variable_set(:@all_tool_names, nil)
    ::Ai::ToolRules::Registry.instance_variable_set(:@catalog_tool_names, nil)
    ::Ai::ToolRules::Registry.instance_variable_set(:@action_type_for, nil)

    # Specs enable flags by default, so this pins every example below to the shipped
    # default.
    stub_feature_flags(duo_workflow_background_fail_closed: false, duo_tool_governance_relaxed_defaults: false)
  end

  context 'when the surface is nil' do
    let(:surface) { nil }

    it 'raises rather than resolving local_access rules' do
      expect { service }.to raise_error(ArgumentError, 'surface is required')
    end
  end

  context 'when the surface is ungoverned' do
    let(:surface) { ::Ai::ToolRules::GovernanceSurface::UNGOVERNED }

    # ToolRule#access_for falls through to local_access for an unrecognised surface, so
    # silently accepting the sentinel would resolve local rules while local governance
    # is off. See gitlab-org/gitlab#622602.
    it 'raises in development and test so the mistake is loud' do
      expect { result }.to raise_error(ArgumentError, /ungoverned/)
    end

    context 'in production, where dev exceptions are only tracked' do
      before do
        allow(::Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)
      end

      it 'fails gracefully onto the callers existing error path', :aggregate_failures do
        expect(result).to be_error
        expect(result.reason).to eq(:ungoverned_surface)
      end

      it 'does not look up any tool rules' do
        expect(::Ai::ToolRule).not_to receive(:for_namespace)

        expect(result.payload).to be_blank
      end

      it 'guards effective_rules too, when called without #execute' do
        expect(::Ai::ToolRule).not_to receive(:for_namespace)

        expect(service.effective_rules).to eq({})
      end

      it 'reports to error tracking, which is the only signal left in production' do
        result

        expect(::Gitlab::ErrorTracking).to have_received(:track_and_raise_for_dev_exception)
          .with(an_instance_of(ArgumentError), namespace_id: namespace.id)
      end
    end
  end

  context 'when the surface is refused' do
    let(:surface) { ::Ai::ToolRules::GovernanceSurface::REFUSED }

    before do
      create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', local_access: :allow)
    end

    it 'raises in development and test so the mistake is loud' do
      expect { result }.to raise_error(ArgumentError, /refused/)
      expect { service.permission_for('create_issue') }.to raise_error(ArgumentError, /refused/)
    end

    context 'in production, where dev exceptions are only tracked' do
      before do
        allow(::Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)
      end

      it 'returns an error instead of policies', :aggregate_failures do
        expect(result).to be_error
        expect(result.reason).to eq(:refused_surface)
      end

      it 'denies a tool that the local rule allows', :aggregate_failures do
        expect(service.permission_for('create_issue')).to eq('deny')
        expect(service.explicit_permission_for('create_issue')).to eq('deny')
      end

      it 'reports to error tracking' do
        service.permission_for('create_issue')

        expect(::Gitlab::ErrorTracking).to have_received(:track_and_raise_for_dev_exception)
          .with(an_instance_of(ArgumentError), namespace_id: namespace.id)
      end

      it 'guards effective_rules too, when called without #execute' do
        expect(::Ai::ToolRule).not_to receive(:for_namespace)

        expect(service.effective_rules).to eq({})
      end

      it 'still fails closed without a namespace', :aggregate_failures do
        service = described_class.new(namespace: nil, surface: surface)

        expect(service.execute.reason).to eq(:refused_surface)
        expect(::Gitlab::ErrorTracking).to have_received(:track_and_raise_for_dev_exception)
          .with(an_instance_of(ArgumentError), namespace_id: nil)
      end
    end
  end

  it 'maps every group to a privilege constant except the known constant-less ones' do
    mapped = ::Ai::ToolRules::Registry::PRIVILEGE_GROUP_MAPPING.keys

    expect(mapped - described_class::PRIVILEGE_GROUP_TO_CONSTANT.keys).to contain_exactly(:agent_internal)
    expect(described_class::PRIVILEGE_GROUP_TO_CONSTANT.keys - mapped).to be_empty
  end

  shared_examples 'disjoint tool lists' do
    it 'puts no tool in more than one list' do
      lists = result.payload.values_at(:pre_approved_tools, :ask_tools, :denied_tools, :default_ask_tools)

      lists.combination(2).each { |list, other| expect(list & other).to be_empty }
    end
  end

  describe 'relaxed defaults' do
    let(:allowed) { result.payload[:pre_approved_tools] }
    let(:held_back) { %w[create_commit dismiss_vulnerability create_vulnerability_issue set_discussion_resolved] }

    context 'when the flag is off' do
      it 'keeps every write tool at ask', :aggregate_failures do
        expect(allowed).not_to include('create_issue', 'update_merge_request')
        expect(result.payload[:default_ask_tools]).to include('create_issue', 'update_merge_request')
      end
    end

    context 'when the flag is on' do
      before do
        stub_feature_flags(duo_tool_governance_relaxed_defaults: namespace)
      end

      it 'pre-approves the relaxed tools and nothing else in the group', :aggregate_failures do
        expect(allowed).to include('create_issue', 'update_merge_request', 'create_merge_request')
        expect(allowed).not_to include(*held_back)
        expect(result.payload[:default_ask_tools]).to include(*held_back)
        expect(result.payload[:default_ask_tools]).not_to include('create_issue')
      end

      it 'does not pre-approve the privilege group', :aggregate_failures do
        expect(result.payload[:pre_approved_agent_privileges]).not_to include(
          ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
        )
        expect(allowed).not_to include('run_command', 'edit_file', 'create_file_with_contents')
      end

      it 'keeps the lists disjoint' do
        lists = result.payload.values_at(:pre_approved_tools, :ask_tools, :denied_tools)

        lists.combination(2).each { |list, other| expect(list & other).to be_empty }
      end

      it 'lets an explicit ask rule win', :aggregate_failures do
        create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :ask)

        expect(allowed).not_to include('create_issue')
        expect(result.payload[:ask_tools]).to include('create_issue')
      end

      it 'lets an explicit deny rule win' do
        create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :deny)

        expect(result.payload[:denied_tools]).to include('create_issue')
      end

      context 'with GitLab MCP server tools governed' do
        it 'pre-approves the built-in tools but not their shared MCP tools', :aggregate_failures do
          expect(allowed).to include('create_merge_request_note', 'create_work_item_note', 'create_work_item')
          expect(allowed).not_to include('gitlab_save_note', 'gitlab_save_work_item')
          expect(result.payload[:default_ask_tools]).to include('gitlab_save_note', 'gitlab_save_work_item')
        end

        it 'keeps the MCP tool default at ask' do
          expect(service.permission_for('save_note')).to eq(Ai::ToolRules::Permissions::ASK)
        end
      end

      context 'when another namespace has the flag' do
        before do
          stub_feature_flags(duo_tool_governance_relaxed_defaults: create(:group))
        end

        it 'does not relax this namespace' do
          expect(allowed).not_to include('create_issue')
        end
      end

      context 'when the namespace opted into background fail-closed' do
        let(:surface) { :background }

        before do
          stub_feature_flags(
            duo_tool_governance_relaxed_defaults: namespace,
            duo_workflow_background_tool_governance: namespace,
            duo_workflow_background_fail_closed: namespace
          )
        end

        it 'still denies the un-ruled write tools', :aggregate_failures do
          expect(allowed).not_to include('create_issue')
          expect(result.payload[:denied_tools]).to include('create_issue')
        end
      end
    end
  end

  describe '#execute' do
    it 'returns a success response' do
      expect(result).to be_success
    end

    # Derived, not hand-listed, so a new LOCAL_ENVIRONMENTS entry is covered here too.
    it 'accepts every surface GovernanceSurface actually emits' do
      emitted = [:web, ::Ai::ToolRules::GovernanceSurface::BACKGROUND] +
        ::Ai::ToolRules::GovernanceSurface::LOCAL_ENVIRONMENTS.map(&:to_sym)

      emitted.each do |surface|
        expect { described_class.new(namespace: namespace, surface: surface).execute }.not_to raise_error
      end
    end

    it 'always includes START_FLOWS in both privilege lists' do
      expect(result.payload[:agent_privileges]).to include(
        ::Ai::DuoWorkflows::Workflow::AgentPrivileges::START_FLOWS
      )
      expect(result.payload[:pre_approved_agent_privileges]).to include(
        ::Ai::DuoWorkflows::Workflow::AgentPrivileges::START_FLOWS
      )
    end

    context 'when no explicit rules are configured' do
      it 'falls back to :ask for non-preapproved groups', :aggregate_failures do
        expect(result.payload[:pre_approved_tools]).not_to be_empty
        expect(result.payload[:pre_approved_agent_privileges]).not_to include(
          ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
        )
      end
    end

    context 'when no rules exist for the namespace' do
      it 'includes all privilege group constants in agent_privileges' do
        expect(result.payload[:agent_privileges]).to include(
          ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_ONLY_GITLAB,
          ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB,
          ::Ai::DuoWorkflows::Workflow::AgentPrivileges::RUN_MCP_TOOLS
        )
      end

      it 'only includes the read-only groups in pre_approved_agent_privileges' do
        expect(result.payload[:pre_approved_agent_privileges]).to match_array([
          ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_ONLY_GITLAB,
          ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_ONLY_FILES,
          ::Ai::DuoWorkflows::Workflow::AgentPrivileges::START_FLOWS
        ])
      end

      it 'returns pre_approved_tools only for preapproved groups', :aggregate_failures do
        expect(result.payload[:pre_approved_tools]).not_to be_empty
        expect(result.payload[:pre_approved_tools]).to include('list_issues', 'read_file')
        expect(result.payload[:pre_approved_tools]).not_to include('create_issue', 'run_command')
        expect(result.payload[:denied_tools]).to be_empty
      end

      it_behaves_like 'disjoint tool lists'
    end

    context 'when rules exist for the namespace' do
      context 'when a group has a deny rule' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :deny)
        end

        it 'includes the group constant in agent_privileges, keeping the category askable' do
          expect(result.payload[:agent_privileges]).to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
        end

        it 'excludes the group from pre_approved_agent_privileges' do
          expect(result.payload[:pre_approved_agent_privileges]).not_to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
        end

        it 'includes the tool in denied_tools' do
          expect(result.payload[:denied_tools]).to include('create_issue')
        end
      end

      # The reported bug: a rule stored on one of these tools was enforced on the other.
      context 'when Create Issue and Create Work Item carry different rules' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :deny)
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_work_item', web_access: :allow)
        end

        it 'enforces each rule on its own tool', :aggregate_failures do
          expect(result.payload[:denied_tools]).to include('create_issue')
          expect(result.payload[:denied_tools]).not_to include('create_work_item')
          expect(result.payload[:pre_approved_tools]).to include('create_work_item')
          expect(result.payload[:pre_approved_tools]).not_to include('create_issue')
        end
      end

      context 'when Create Issue and Create Work Item are both denied' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :deny)
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_work_item', web_access: :deny)
        end

        it 'denies both tools' do
          expect(result.payload[:denied_tools]).to include('create_issue', 'create_work_item')
        end
      end

      context 'when a group has an ask rule' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :ask)
        end

        it 'includes the group constant in agent_privileges' do
          expect(result.payload[:agent_privileges]).to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
        end

        it 'excludes the group from pre_approved_agent_privileges' do
          expect(result.payload[:pre_approved_agent_privileges]).not_to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
        end

        it 'does not include the tool in pre_approved_tools' do
          expect(result.payload[:pre_approved_tools]).not_to include('create_issue')
        end

        it 'includes the tool in ask_tools' do
          expect(result.payload[:ask_tools]).to include('create_issue')
        end
      end

      context 'when every tool in the default-allow groups is set to ask' do
        # Derived from the constant, so this keeps covering every group that defaults to
        # allow rather than the single group that did when it was written. It cannot
        # catch a change to the constant itself; the hardcoded example under "when no
        # rules exist for the namespace" is the membership guard.
        let(:default_allow_tools) do
          ::Ai::ToolRules::Registry.all_tool_names.select do |name|
            ::Ai::ToolRules::Registry::DEFAULT_PREAPPROVED_GROUPS.include?(
              ::Ai::ToolRules::Registry::PRIVILEGE_GROUP_FOR[name]
            )
          end
        end

        before do
          default_allow_tools.each do |tool_name|
            create(:ai_tool_rule, namespace: namespace, tool_name: tool_name, web_access: :ask)
          end
        end

        it 'reports the asked tools rather than an empty resolution', :aggregate_failures do
          # The strictest configuration an admin can apply must not be
          # indistinguishable from "no governance configured" -- consumers infer
          # whether governance is active from these lists.
          expect(result.payload[:pre_approved_tools]).to be_empty
          expect(result.payload[:denied_tools]).to be_empty
          mcp_spellings = default_allow_tools.flat_map do |name|
            ::Ai::ToolRules::GovernedMcpTools.for(namespace).spellings_for(name)
          end

          expect(mcp_spellings).to include('gitlab_get_workitem_notes')
          expect(result.payload[:ask_tools]).to match_array(
            ::Ai::ToolRules::Registry.to_mcp_tool_names(default_allow_tools) + mcp_spellings
          )
        end
      end

      context 'when one tool has an allow rule and the rest of the group is unconfigured' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :allow)
        end

        it 'includes the group constant in agent_privileges' do
          expect(result.payload[:agent_privileges]).to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
        end

        it 'excludes the group from pre_approved_agent_privileges' do
          # Unconfigured tools keep the group's ask default, so one allow must not
          # pre-approve the whole group.
          expect(result.payload[:pre_approved_agent_privileges]).not_to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
        end

        it 'includes the allowed tool in pre_approved_tools' do
          expect(result.payload[:pre_approved_tools]).to include('create_issue')
        end

        it 'leaves the other payload lists unaffected by the group demotion', :aggregate_failures do
          expect(result.payload[:pre_approved_tools]).not_to include('update_issue', 'create_merge_request')
          expect(result.payload[:denied_tools]).to be_empty
          expect(result.payload[:ask_tools]).to be_empty
        end
      end

      context 'when every governed tool in a group has an allow rule' do
        before_all do
          ::Ai::ToolRules::Registry.governed_tool_names_for(group_name: :read_write_gitlab).each do |tool_name|
            create(:ai_tool_rule, namespace: namespace, tool_name: tool_name, web_access: :allow)
          end
        end

        it 'includes the group constant in pre_approved_agent_privileges' do
          # Mapped names without a catalog entry can never carry a rule, so they must
          # not block pre-approval of an otherwise fully configured group.
          expect(result.payload[:pre_approved_agent_privileges]).to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
        end
      end

      context 'when every governed tool except one has an allow rule' do
        before_all do
          ::Ai::ToolRules::Registry.governed_tool_names_for(group_name: :read_write_gitlab).each do |tool_name|
            next if tool_name == 'update_issue'

            create(:ai_tool_rule, namespace: namespace, tool_name: tool_name, web_access: :allow)
          end
        end

        it 'excludes the group from pre_approved_agent_privileges' do
          expect(result.payload[:pre_approved_agent_privileges]).not_to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
        end
      end

      context 'when every governed tool in a group has a deny rule' do
        before_all do
          ::Ai::ToolRules::Registry.governed_tool_names_for(group_name: :read_write_gitlab).each do |tool_name|
            create(:ai_tool_rule, namespace: namespace, tool_name: tool_name, web_access: :deny)
          end
        end

        it 'excludes the group constant from agent_privileges' do
          # Only a full, deliberate denial of every governed tool excludes the
          # category; a partial denial resolves to ask so admins can still be
          # asked about the other tools in the group.
          expect(result.payload[:agent_privileges]).not_to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
        end

        it 'excludes the group from pre_approved_agent_privileges' do
          expect(result.payload[:pre_approved_agent_privileges]).not_to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
        end

        it 'includes every governed tool in denied_tools' do
          expect(result.payload[:denied_tools]).to include('create_issue', 'create_work_item', 'update_issue')
        end
      end

      context 'when every governed tool except one has a deny rule' do
        before_all do
          ::Ai::ToolRules::Registry.governed_tool_names_for(group_name: :read_write_gitlab).each do |tool_name|
            next if tool_name == 'update_issue'

            create(:ai_tool_rule, namespace: namespace, tool_name: tool_name, web_access: :deny)
          end
        end

        it 'keeps the group in agent_privileges because one tool is not denied' do
          expect(result.payload[:agent_privileges]).to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
        end
      end

      context 'when every governed tool is configured with only deny and ask (no allow)' do
        before_all do
          tools = ::Ai::ToolRules::Registry.governed_tool_names_for(group_name: :read_write_gitlab)
          tools.each_with_index do |tool_name, index|
            access = index.even? ? :deny : :ask
            create(:ai_tool_rule, namespace: namespace, tool_name: tool_name, web_access: access)
          end
        end

        it 'resolves to ask, not allow and not full deny', :aggregate_failures do
          expect(result.payload[:agent_privileges]).to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
          expect(result.payload[:pre_approved_agent_privileges]).not_to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
        end
      end

      context 'when a single-tool group has an allow rule' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'run_git_command', web_access: :allow)
        end

        it 'includes the group constant in pre_approved_agent_privileges' do
          expect(result.payload[:pre_approved_agent_privileges]).to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::USE_GIT
          )
        end
      end

      context 'when a single-tool group has a deny rule' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'run_git_command', web_access: :deny)
        end

        it 'excludes the group constant from agent_privileges because the only tool is denied' do
          expect(result.payload[:agent_privileges]).not_to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::USE_GIT
          )
        end

        it 'includes the tool in denied_tools' do
          expect(result.payload[:denied_tools]).to include('run_git_command')
        end
      end

      context 'when a single-tool group has a rule with no value for the queried surface' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'run_git_command',
            web_access: nil, local_access: :allow)
        end

        it 'treats the rule as unconfigured and excludes the group from pre-approval' do
          expect(result.payload[:pre_approved_agent_privileges]).not_to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::USE_GIT
          )
        end
      end

      context 'when a default-allow group has a partial allow rule' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'list_issues', web_access: :allow)
        end

        it 'keeps the group pre-approved because unconfigured tools default to allow' do
          expect(result.payload[:pre_approved_agent_privileges]).to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_ONLY_GITLAB
          )
        end
      end

      context 'when a default-allow group has an ask rule' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'get_issue', web_access: :ask)
        end

        it 'excludes the group from pre_approved_agent_privileges' do
          expect(result.payload[:pre_approved_agent_privileges]).not_to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_ONLY_GITLAB
          )
        end

        # The group constant is gone, so pre-approval has to be carried per tool or the
        # tools an admin never configured are demoted too. The settings page still shows
        # those as allow, so dropping them would enforce something it does not display.
        it 'keeps the tools that still resolve to allow', :aggregate_failures do
          expect(result.payload[:pre_approved_tools]).to include('list_issues')
          expect(result.payload[:pre_approved_tools]).not_to include('get_issue')
          expect(result.payload[:ask_tools]).to include('get_issue')
        end
      end

      context 'when a default-allow group has a deny rule' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'get_issue', web_access: :deny)
        end

        it 'keeps the tools that still resolve to allow', :aggregate_failures do
          expect(result.payload[:pre_approved_tools]).to include('list_issues')
          expect(result.payload[:pre_approved_tools]).not_to include('get_issue')
          expect(result.payload[:denied_tools]).to include('get_issue')
        end
      end

      context 'when a privilege group maps a tool that has no catalog entry' do
        let(:uncatalogued) do
          ::Ai::ToolRules::Registry::PRIVILEGE_GROUP_MAPPING[:read_only_gitlab] -
            ::Ai::ToolRules::Registry.all_tool_names
        end

        # Such a name can never carry an Ai::ToolRule, so pre-approving it would grant
        # something no admin is able to deny.
        it 'never pre-approves it', :aggregate_failures do
          expect(uncatalogued).not_to be_empty
          expect(result.payload[:pre_approved_tools] & uncatalogued).to be_empty
        end
      end

      context 'when tools in a group have mixed permissions' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :allow)
          create(:ai_tool_rule, namespace: namespace, tool_name: 'update_issue', web_access: :deny)
        end

        it 'keeps the group in agent_privileges because the group is not fully denied' do
          expect(result.payload[:agent_privileges]).to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
        end

        it 'includes the allowed tool in pre_approved_tools' do
          expect(result.payload[:pre_approved_tools]).to include('create_issue')
        end

        it 'includes the denied tool in denied_tools' do
          expect(result.payload[:denied_tools]).to include('update_issue')
        end
      end
    end

    context 'when read_only_files group has a rule' do
      context 'when a tool in the group is denied' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'read_file', web_access: :deny)
        end

        it 'includes READ_ONLY_FILES in agent_privileges and includes the tool in denied_tools',
          :aggregate_failures do
          expect(result.payload[:agent_privileges]).to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_ONLY_FILES
          )
          expect(result.payload[:denied_tools]).to include('read_file')
        end
      end
    end

    context 'when a rule targets a group with no privilege constant' do
      let(:read_only_gitlab) { ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_ONLY_GITLAB }

      it 'pre-approves notify_me_when by default' do
        expect(result.payload[:pre_approved_tools]).to include('notify_me_when')
      end

      %i[ask deny].each do |mode|
        context "when notify_me_when is set to #{mode}" do
          before do
            create(:ai_tool_rule, namespace: namespace, tool_name: 'notify_me_when', web_access: mode)
          end

          it 'enforces the rule on that tool alone', :aggregate_failures do
            payload = result.payload

            expect(payload[mode == :ask ? :ask_tools : :denied_tools]).to include('notify_me_when')
            expect(payload[:pre_approved_tools]).not_to include('notify_me_when')
            expect(payload[:pre_approved_agent_privileges]).to include(read_only_gitlab)
            expect(payload[:agent_privileges]).to all(be_present)
          end
        end
      end
    end

    context 'when surface is local' do
      let(:surface) { :local }

      before do
        create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue',
          web_access: :deny, local_access: :allow)
      end

      it 'uses local_access instead of web_access', :aggregate_failures do
        # local_access: :allow (not web_access: :deny) governs this surface, so
        # create_issue resolves to allow here; this spec is about surface
        # selection, not the deny-scoping safeguard.
        expect(result.payload[:agent_privileges]).to include(
          ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
        )
        expect(result.payload[:pre_approved_agent_privileges]).not_to include(
          ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
        )
        expect(result.payload[:pre_approved_tools]).to include('create_issue')
      end

      it_behaves_like 'disjoint tool lists'
    end

    context 'when surface is ambient' do
      let(:surface) { :ambient }

      before do
        create(:ai_tool_rule, namespace: namespace, tool_name: 'run_git_command', web_access: :allow)
      end

      it 'treats ambient as a web surface' do
        expect(result.payload[:pre_approved_agent_privileges]).to include(
          ::Ai::DuoWorkflows::Workflow::AgentPrivileges::USE_GIT
        )
      end
    end

    context 'when surface is messaging' do
      let(:surface) { :messaging }

      def resolve(surface)
        described_class.new(namespace: namespace, surface: surface).execute.payload
      end

      # Day one: with no messaging rule set, Slack must resolve exactly as it did on web.
      context 'with no messaging_access set' do
        it 'resolves the same as web with no rules', :aggregate_failures do
          expect(resolve(:messaging)).to eq(resolve(:web))
        end

        it 'resolves the same as web with web rules', :aggregate_failures do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :deny)
          create(:ai_tool_rule, namespace: namespace, tool_name: 'update_issue', web_access: :ask)
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_merge_request_note', web_access: :allow)

          expect(resolve(:messaging)).to eq(resolve(:web))
          expect(result.payload[:denied_tools]).to include('create_issue')
          expect(result.payload[:ask_tools]).to include('update_issue')
        end

        it 'keeps relaxed defaults when the relaxed-defaults flag is on', :aggregate_failures do
          stub_feature_flags(duo_tool_governance_relaxed_defaults: namespace)

          expect(resolve(:messaging)).to eq(resolve(:web))
          expect(result.payload[:pre_approved_tools]).to include('create_issue')
        end
      end

      context 'with messaging_access set' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :deny,
            messaging_access: :allow)
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_merge_request_note', web_access: :allow,
            messaging_access: :ask)
        end

        it 'applies messaging_access on the messaging surface', :aggregate_failures do
          expect(result.payload[:pre_approved_tools]).to include('create_issue')
          expect(result.payload[:denied_tools]).not_to include('create_issue')
          expect(result.payload[:ask_tools]).to include('create_merge_request_note')
        end

        it 'leaves web chat on web_access', :aggregate_failures do
          web = resolve(:web)

          expect(web[:denied_tools]).to include('create_issue')
          expect(web[:ask_tools]).not_to include('create_merge_request_note')
          expect(web[:pre_approved_tools]).to include('create_merge_request_note')
        end
      end

      context 'when a project rule tries to loosen the group' do
        let_it_be(:project) { create(:project, namespace: namespace) }

        subject(:service) { described_class.new(namespace: namespace, surface: surface, project: project) }

        # A project Cloud access rule also binds External surfaces for GitLab Duo while the project sets no value there.
        it 'applies a project web Deny over a group messaging Allow' do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :allow,
            messaging_access: :allow)
          create(:ai_tool_rule, namespace: namespace, project: project, tool_name: 'create_issue', web_access: :deny)

          expect(result.payload[:denied_tools]).to include('create_issue')
        end

        it 'keeps the group web Deny the messaging surface inherits' do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :deny)
          build(:ai_tool_rule, namespace: namespace, project: project, tool_name: 'create_issue',
            messaging_access: :allow).save!(validate: false)

          expect(result.payload[:denied_tools]).to include('create_issue')
        end
      end
    end

    context 'when project is provided' do
      let_it_be(:project) { create(:project, namespace: namespace) }

      subject(:service) { described_class.new(namespace: namespace, surface: surface, project: project) }

      context 'when project has no rules — inherits namespace rules' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :ask)
        end

        it 'uses the namespace rule', :aggregate_failures do
          expect(result.payload[:agent_privileges]).to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
          expect(result.payload[:pre_approved_agent_privileges]).not_to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
        end
      end

      context 'when project escalates namespace rule (ask → deny)' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :ask)
          create(:ai_tool_rule, namespace: namespace, project: project, tool_name: 'create_issue', web_access: :deny)
        end

        it 'applies the more restrictive project rule to the tool without denying the whole group',
          :aggregate_failures do
          expect(result.payload[:agent_privileges]).to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
          expect(result.payload[:denied_tools]).to include('create_issue')
        end
      end

      context 'when only a project rule exists with no namespace rule' do
        before do
          create(:ai_tool_rule, namespace: namespace, project: project, tool_name: 'create_issue', web_access: :deny)
        end

        it 'applies the project rule' do
          expect(result.payload[:denied_tools]).to include('create_issue')
        end
      end

      context 'when a project allow rule is the only rule in the group' do
        before do
          create(:ai_tool_rule, namespace: namespace, project: project, tool_name: 'create_issue', web_access: :allow)
        end

        it 'excludes the group from pre-approval but keeps the tool in pre_approved_tools',
          :aggregate_failures do
          expect(result.payload[:pre_approved_agent_privileges]).not_to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
          expect(result.payload[:pre_approved_tools]).to include('create_issue')
        end
      end

      context 'when namespace rule has nil for the queried surface' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: nil, local_access: :deny)
          create(:ai_tool_rule, namespace: namespace, project: project, tool_name: 'create_issue', web_access: :allow)
        end

        it 'allows project rule to set the unconfigured surface' do
          expect(result.payload[:pre_approved_tools]).to include('create_issue')
        end
      end

      context 'when project rule has nil for the queried surface' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :ask)
          create(:ai_tool_rule, namespace: namespace, project: project, tool_name: 'create_issue', web_access: nil,
            local_access: :deny)
        end

        it 'keeps the namespace rule for the unconfigured surface', :aggregate_failures do
          expect(result.payload[:agent_privileges]).to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
          expect(result.payload[:pre_approved_agent_privileges]).not_to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
        end
      end
    end

    context 'when surface is background' do
      let(:surface) { :background }

      context 'when no background rule is set' do
        it 'coerces the ask default to allow so un-ruled tools run (nil->allow rollout)', :aggregate_failures do
          # run_command defaults to :ask on web/local; on a background flow there is no
          # approver, so it must resolve to allow rather than land in neither list.
          expect(result.payload[:denied_tools]).to be_empty
          expect(result.payload[:agent_privileges]).to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::RUN_COMMANDS
          )
          expect(result.payload[:pre_approved_agent_privileges]).to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::RUN_COMMANDS
          )
        end
      end

      context 'when a web ask rule exists but the surface is background' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :ask)
        end

        it 'returns no ask_tools' do
          # `ask` is not a valid background permission (BACKGROUND_ACCESS_LEVELS
          # excludes it) -- a background flow has no human to approve.
          expect(result.payload[:ask_tools]).to be_empty
        end
      end

      context 'when a background_access deny rule is set' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', background_access: :deny)
        end

        it 'includes the tool in denied_tools' do
          expect(result.payload[:denied_tools]).to include('create_issue')
        end
      end

      context 'when a background_access deny rule demotes a group' do
        before do
          # update_issue has no MCP alias, so no unruled sibling can be emitted under the
          # same name and mask whether the denied tool itself left the allow list.
          create(:ai_tool_rule, namespace: namespace, tool_name: 'update_issue', background_access: :deny)
        end

        # The group default coerces to allow here, so the mixed verdict pre-approves the
        # other write tools per tool, matching what the settings page shows for them.
        it 'keeps the other tools pre-approved per tool', :aggregate_failures do
          expect(result.payload[:pre_approved_agent_privileges]).not_to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
          expect(result.payload[:pre_approved_tools]).to include('create_merge_request')
          expect(result.payload[:pre_approved_tools]).not_to include('update_issue')
          expect(result.payload[:denied_tools]).to include('update_issue')
        end
      end

      context 'when a background_access allow rule is set' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', background_access: :allow)
        end

        it 'includes the tool in pre_approved_tools and not denied', :aggregate_failures do
          expect(result.payload[:pre_approved_tools]).to include('create_issue')
          expect(result.payload[:denied_tools]).not_to include('create_issue')
        end

        it 'keeps the group pre-approved even though the rest of the group is unconfigured' do
          # On the background surface the group default coerces to allow, so a
          # partial configuration must not demote the group there.
          expect(result.payload[:pre_approved_agent_privileges]).to include(
            ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
          )
        end
      end

      context 'when a Cloud block exists with background_access unset' do
        # read_file has no distinct MCP alias in its group, so an unruled sibling can't mask the result.
        where(:web_access) { %i[ask deny] }

        with_them do
          before do
            create(:ai_tool_rule, namespace: namespace, tool_name: 'read_file', web_access: web_access)
          end

          it 'denies the tool, as Cloud access does for a flow that cannot ask', :aggregate_failures do
            expect(result.payload[:denied_tools]).to include('read_file')
            expect(result.payload[:pre_approved_tools]).not_to include('read_file')
          end
        end
      end

      context 'when the group allows the tool on background and the project blocks it on Cloud' do
        let_it_be(:project) { create(:project, namespace: namespace) }

        subject(:service) { described_class.new(namespace: namespace, surface: surface, project: project) }

        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'read_file', web_access: nil,
            background_access: :allow)
          create(:ai_tool_rule, namespace: namespace, project: project, tool_name: 'read_file', web_access: :deny)
        end

        it 'denies the tool, since the project rule inherits its Cloud block' do
          expect(result.payload[:denied_tools]).to include('read_file')
        end
      end

      context 'when a Cloud allow or local-only rule exists with background_access unset' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'read_file', web_access: :allow)
          create(:ai_tool_rule, namespace: namespace, tool_name: 'list_issues', web_access: nil, local_access: :deny)
        end

        it 'applies the default, matching the displayed value', :aggregate_failures do
          expect(result.payload[:pre_approved_tools]).to include('read_file', 'list_issues')
          expect(result.payload[:denied_tools]).not_to include('read_file', 'list_issues')
        end
      end

      context 'when the namespace opted into fail-closed' do
        let(:privileges) { ::Ai::DuoWorkflows::Workflow::AgentPrivileges }

        before do
          stub_feature_flags(duo_workflow_background_fail_closed: namespace)
        end

        context 'when no background rule is set' do
          it 'denies un-ruled write and execute tools by name and drops their privileges', :aggregate_failures do
            expect(result.payload[:denied_tools]).to include(
              'create_issue', 'create_file_with_contents', 'edit_file', 'mkdir', 'run_tests',
              'run_command', 'run_git_command'
            )
            expect(result.payload[:agent_privileges]).not_to include(
              privileges::READ_WRITE_GITLAB, privileges::READ_WRITE_FILES, privileges::RUN_COMMANDS,
              privileges::USE_GIT
            )
          end

          it 'keeps reads, agent_internal and the MCP privilege allowed', :aggregate_failures do
            expect(result.payload[:pre_approved_agent_privileges]).to include(
              privileges::READ_ONLY_GITLAB, privileges::READ_ONLY_FILES, privileges::RUN_MCP_TOOLS
            )
            expect(result.payload[:pre_approved_tools]).to include('read_file', 'list_issues', 'notify_me_when')
            expect(result.payload[:denied_tools]).not_to include('read_file', 'list_issues', 'notify_me_when')
          end
        end

        context 'when only some tools in a group are allowed' do
          before do
            create(:ai_tool_rule, namespace: namespace, tool_name: 'edit_file', background_access: :allow)
          end

          it 'denies the unset tools of the group by name', :aggregate_failures do
            expect(result.payload[:agent_privileges]).to include(privileges::READ_WRITE_FILES)
            expect(result.payload[:pre_approved_tools]).to include('edit_file')
            expect(result.payload[:denied_tools]).to include('create_file_with_contents', 'mkdir', 'run_tests')
            expect(result.payload[:denied_tools]).not_to include('edit_file')
          end
        end

        context 'when a background allow rule is set' do
          before do
            create(:ai_tool_rule, namespace: namespace, tool_name: 'run_command', background_access: :allow)
          end

          it 'keeps the tool allowed', :aggregate_failures do
            expect(result.payload[:pre_approved_agent_privileges]).to include(privileges::RUN_COMMANDS)
            expect(result.payload[:denied_tools]).not_to include('run_command')
          end
        end

        context 'when a web rule exists with background_access unset' do
          before do
            create(:ai_tool_rule, namespace: namespace, tool_name: 'run_command', web_access: :allow)
          end

          it 'denies the tool, since only the background value counts here' do
            expect(result.payload[:denied_tools]).to include('run_command')
          end
        end

        context 'with a project background allow rule' do
          let_it_be(:project) { create(:project, namespace: namespace) }

          subject(:service) { described_class.new(namespace: namespace, surface: surface, project: project) }

          before do
            # Saved before the group opted in, which the validation would otherwise reject.
            build(:ai_tool_rule, namespace: namespace, project: project, tool_name: 'run_command',
              background_access: :allow).save!(validate: false)
          end

          it 'keeps the tool denied, as a group deny rule would' do
            expect(result.payload[:denied_tools]).to include('run_command')
          end

          context 'when the group also allows the tool' do
            before do
              create(:ai_tool_rule, namespace: namespace, tool_name: 'run_command', background_access: :allow)
            end

            it 'allows the tool' do
              expect(result.payload[:denied_tools]).not_to include('run_command')
            end
          end
        end

        context 'when the surface is web' do
          let(:surface) { :web }

          it 'leaves the web defaults alone' do
            expect(result.payload[:denied_tools]).to be_empty
          end
        end
      end

      context 'when another namespace opted into fail-closed' do
        before do
          stub_feature_flags(duo_workflow_background_fail_closed: create(:group))
        end

        it 'keeps un-ruled tools allowed' do
          expect(result.payload[:denied_tools]).to be_empty
        end
      end
    end

    context 'when surface is web and a background-only rule exists' do
      let(:surface) { :web }

      before do
        # A background-only rule leaves web_access nil; on web it must fall back to the
        # group default, so a background rule never demotes a default-allow tool on web.
        create(:ai_tool_rule, namespace: namespace, tool_name: 'list_issues', web_access: nil, background_access: :deny)
      end

      it 'keeps the default-allow tool pre-approved on web, matching the displayed default' do
        expect(result.payload[:pre_approved_tools]).to include('list_issues')
      end
    end

    context 'with first-party client tools' do
      let(:tool_name) { 'mcp__duo__review' }

      before do
        stub_feature_flags(duo_cli_first_party_tools: namespace)
      end

      # Only a deny is mirrored into the lists, so a DWS that predates first_party_tools
      # never pre-approves, or governs away, a client tool by this name.
      context 'without a rule' do
        it 'resolves the registry default without listing the tool', :aggregate_failures do
          expect(result.payload[:first_party_tools]).to eq(tool_name => 'allow')
          expect(result.payload.values_at(:pre_approved_tools, :ask_tools, :denied_tools).flatten)
            .not_to include(tool_name)
        end
      end

      context 'with a namespace ask rule' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: tool_name, web_access: :ask)
        end

        it 'asks for the tool without listing it', :aggregate_failures do
          expect(result.payload[:first_party_tools]).to eq(tool_name => 'ask')
          expect(result.payload.values_at(:pre_approved_tools, :ask_tools, :denied_tools).flatten)
            .not_to include(tool_name)
        end
      end

      context 'with a namespace deny rule' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: tool_name, web_access: :deny)
        end

        it 'denies the tool', :aggregate_failures do
          expect(result.payload[:first_party_tools]).to eq(tool_name => 'deny')
          expect(result.payload[:denied_tools]).to include(tool_name)
          expect(result.payload[:pre_approved_tools]).not_to include(tool_name)
        end
      end

      context 'with a project deny rule over a namespace allow rule' do
        let_it_be(:project) { create(:project, namespace: namespace) }

        subject(:service) { described_class.new(namespace: namespace, surface: surface, project: project) }

        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: tool_name, web_access: :allow)
          create(:ai_tool_rule, namespace: namespace, project: project, tool_name: tool_name, web_access: :deny)
        end

        it 'applies the more restrictive project rule', :aggregate_failures do
          expect(result.payload[:first_party_tools]).to eq(tool_name => 'deny')
          expect(result.payload[:denied_tools]).to include(tool_name)
          expect(result.payload[:pre_approved_tools]).not_to include(tool_name)
        end
      end

      context 'with a rule for another surface only' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: tool_name, web_access: nil, local_access: :deny)
        end

        it 'keeps the default on this surface' do
          expect(result.payload[:first_party_tools]).to eq(tool_name => 'allow')
        end
      end

      # As the only member of run_mcp_tools, an allow would pre-approve every MCP tool.
      it 'leaves the agent privileges untouched by an allow rule', :aggregate_failures do
        baseline = described_class.new(namespace: namespace, surface: surface).execute.payload
        create(:ai_tool_rule, namespace: namespace, tool_name: tool_name, web_access: :allow)

        expect(result.payload[:pre_approved_agent_privileges]).not_to include(
          ::Ai::DuoWorkflows::Workflow::AgentPrivileges::RUN_MCP_TOOLS
        )
        expect(result.payload[:agent_privileges]).to match_array(baseline[:agent_privileges])
        expect(result.payload[:pre_approved_agent_privileges]).to match_array(baseline[:pre_approved_agent_privileges])
      end

      context 'when surface is background' do
        let(:surface) { :background }

        it 'resolves the default to allow' do
          expect(result.payload[:first_party_tools]).to eq(tool_name => 'allow')
        end
      end

      # A rule saved while the flag was on must not outlive the flag.
      it 'ignores the tool, and any rule on it, when duo_cli_first_party_tools is disabled', :aggregate_failures do
        create(:ai_tool_rule, namespace: namespace, tool_name: tool_name, web_access: :deny)
        stub_feature_flags(duo_cli_first_party_tools: false)

        expect(result.payload[:first_party_tools]).to eq({})
        expect(result.payload.values_at(:pre_approved_tools, :ask_tools, :denied_tools).flatten)
          .not_to include(tool_name)
      end

      it 'resolves no first-party tools for a root group the flag is not enabled for' do
        other_payload = described_class.new(namespace: create(:group), surface: surface).execute.payload

        expect(other_payload[:first_party_tools]).to eq({})
      end
    end

    context 'with tools left at a default of ask' do
      let(:surface) { :ide }
      let(:default_ask_tools) { result.payload[:default_ask_tools] }

      it 'lists the unconfigured tools of every default-ask group', :aggregate_failures do
        expect(default_ask_tools).to include(
          'create_issue', 'create_file_with_contents', 'edit_file', 'run_command', 'run_git_command'
        )
        expect(result.payload[:ask_tools]).to be_empty
      end

      it 'never lists a tool of a default-allow group' do
        default_allow = ::Ai::ToolRules::Registry::DEFAULT_PREAPPROVED_GROUPS.flat_map do |group|
          ::Ai::ToolRules::Registry.governed_tool_names_for(group_name: group)
        end

        expect(default_ask_tools & default_allow).to be_empty
      end

      it_behaves_like 'disjoint tool lists'

      where(access: %i[ask allow deny])

      with_them do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'run_command', local_access: access)
        end

        it 'drops a tool with an explicit rule for this surface' do
          expect(default_ask_tools).not_to include('run_command')
        end

        it_behaves_like 'disjoint tool lists'
      end

      context 'with a project rule' do
        let_it_be(:project) { create(:project, namespace: namespace) }

        subject(:service) { described_class.new(namespace: namespace, surface: surface, project: project) }

        before do
          create(:ai_tool_rule, namespace: namespace, project: project, tool_name: 'edit_file', local_access: :ask)
        end

        it 'drops the tool the project rules on' do
          expect(default_ask_tools).not_to include('edit_file')
        end
      end

      context 'when surface is background' do
        let(:surface) { :background }

        it 'lists nothing' do
          expect(default_ask_tools).to be_empty
        end
      end

      context 'with a GitLab MCP server catalog' do
        let(:mcp_tools) do
          instance_double(Ai::ToolRules::GovernedMcpTools, empty?: false, rulable_names: %w[search manage_pipeline])
        end

        before do
          allow(Ai::ToolRules::GovernedMcpTools).to receive(:for).with(namespace).and_return(mcp_tools)
          allow(mcp_tools).to receive(:spellings_for).and_return([])
          allow(mcp_tools).to receive(:spellings_for).with('search').and_return(['gitlab_search'])
          allow(mcp_tools).to receive(:spellings_for).with('manage_pipeline').and_return(['gitlab_manage_pipeline'])
          allow(mcp_tools).to receive(:spellings_for).with('create_issue').and_return(['gitlab_create_issue'])
        end

        it 'never lists an MCP-only tool' do
          expect(default_ask_tools)
            .not_to include('search', 'gitlab_search', 'manage_pipeline', 'gitlab_manage_pipeline')
        end

        # Same spellings as the allow list: a catalog tool's own MCP spelling, never its twin's.
        it "lists a catalog tool's MCP spelling" do
          expect(default_ask_tools).to include('create_issue', 'gitlab_create_issue')
        end

        it 'drops an MCP spelling another rule settled' do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'search', local_access: :ask)
          allow(mcp_tools).to receive(:spellings_for).with('create_issue').and_return(['gitlab_search'])

          expect(default_ask_tools).not_to include('gitlab_search')
        end

        it_behaves_like 'disjoint tool lists'
      end
    end

    context 'with GitLab MCP server tool governance' do
      let(:mcp_tools) do
        instance_double(
          Ai::ToolRules::GovernedMcpTools,
          empty?: false,
          rulable_names: %w[search manage_pipeline]
        )
      end

      let(:baseline_payload) { described_class.new(namespace: namespace, surface: surface).execute.payload }

      def stub_governed_mcp_tools(catalog)
        allow(Ai::ToolRules::GovernedMcpTools).to receive(:for).with(namespace).and_return(catalog)
      end

      before do
        allow(mcp_tools).to receive(:spellings_for).and_return([])
        allow(mcp_tools).to receive(:spellings_for).with('search').and_return(['gitlab_search'])
        allow(mcp_tools).to receive(:spellings_for).with('manage_pipeline')
          .and_return(['gitlab_manage_pipeline'])
        allow(mcp_tools).to receive(:spellings_for).with('get_work_item_notes')
          .and_return(['gitlab_get_workitem_notes'])
      end

      context 'with the real catalog' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'get_work_item_notes', web_access: :deny)
        end

        it 'denies the catalog name and its MCP spelling' do
          expect(result.payload[:denied_tools])
            .to contain_exactly('get_work_item_notes', 'gitlab_get_workitem_notes')
        end
      end

      # The MCP work item tool creates issues too, so a Create Issue deny reaches it even
      # when Create Work Item is allowed. The bare Create Work Item tool keeps its own verdict.
      context 'with the real catalog and a Create Issue deny beside a Create Work Item allow' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :deny)
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_work_item', web_access: :allow)
        end

        it 'denies issue creation on both transports without renaming the rule', :aggregate_failures do
          expect(result.payload[:denied_tools]).to include('create_issue', 'gitlab_save_work_item')
          expect(result.payload[:denied_tools]).not_to include('create_work_item')
          expect(result.payload[:pre_approved_tools]).to include('create_work_item')
          expect(result.payload[:pre_approved_tools]).not_to include('create_issue', 'gitlab_save_work_item')
        end
      end

      context 'with the real catalog and a Create Issue ask beside a Create Work Item allow' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :ask)
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_work_item', web_access: :allow)
        end

        it 'asks for the shared MCP spelling rather than pre-approving it', :aggregate_failures do
          expect(result.payload[:ask_tools]).to include('create_issue', 'gitlab_save_work_item')
          expect(result.payload[:pre_approved_tools]).to include('create_work_item')
          expect(result.payload[:pre_approved_tools]).not_to include('gitlab_save_work_item')
          expect(result.payload[:denied_tools]).to be_empty
        end
      end

      context 'with the real catalog and a Create Issue deny beside a Create Work Item ask' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :deny)
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_work_item', web_access: :ask)
        end

        it 'denies the shared MCP spelling rather than asking for it', :aggregate_failures do
          expect(result.payload[:denied_tools]).to include('create_issue', 'gitlab_save_work_item')
          expect(result.payload[:ask_tools]).to include('create_work_item')
          expect(result.payload[:ask_tools]).not_to include('gitlab_save_work_item')
        end
      end

      context 'with the real catalog and a Create Issue allow beside a Create Work Item deny' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :allow)
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_work_item', web_access: :deny)
        end

        it 'keeps the Create Work Item deny on both of its transports', :aggregate_failures do
          expect(result.payload[:denied_tools]).to include('create_work_item', 'gitlab_save_work_item')
          expect(result.payload[:denied_tools]).not_to include('create_issue')
          expect(result.payload[:pre_approved_tools]).to include('create_issue')
          expect(result.payload[:pre_approved_tools]).not_to include('gitlab_save_work_item')
        end
      end

      # The MCP work item tool also updates work items, which no Create Issue rule speaks for,
      # so a Create Issue allow must not pre-approve it.
      context 'with the real catalog and a Create Issue allow alone' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :allow)
        end

        it 'pre-approves issue creation on both transports but not the shared MCP tool', :aggregate_failures do
          expect(result.payload[:pre_approved_tools]).to include('create_issue', 'gitlab_create_issue')
          expect(result.payload[:pre_approved_tools]).not_to include('gitlab_save_work_item')
          expect(result.payload[:ask_tools]).not_to include('gitlab_save_work_item')
          expect(result.payload[:denied_tools]).to be_empty
        end
      end

      # `save_work_item` both creates and updates, so the two catalog rules meet on one spelling.
      context 'with the real catalog and an Update Work Item deny beside a Create Work Item allow' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'update_work_item', web_access: :deny)
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_work_item', web_access: :allow)
        end

        it 'denies the shared MCP tool and keeps the native create tool pre-approved', :aggregate_failures do
          expect(result.payload[:denied_tools]).to include('update_work_item', 'gitlab_save_work_item')
          expect(result.payload[:pre_approved_tools]).to include('create_work_item')
          expect(result.payload[:pre_approved_tools]).not_to include('gitlab_save_work_item')
        end
      end

      context 'when the catalog is empty' do
        before do
          stub_governed_mcp_tools(Ai::ToolRules::GovernedMcpTools.none)
        end

        it 'emits exactly what it emits with no MCP catalog at all' do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'get_work_item_notes', web_access: :deny)

          expect(result.payload[:pre_approved_tools]).to match_array(baseline_payload[:pre_approved_tools])
          expect(result.payload[:denied_tools]).to match_array(baseline_payload[:denied_tools])
          expect(result.payload[:ask_tools]).to match_array(baseline_payload[:ask_tools])
        end
      end

      context 'when the catalog is populated' do
        before do
          stub_governed_mcp_tools(mcp_tools)
        end

        context 'without any rule' do
          it 'adds no MCP name of its own, leaving the annotation-derived list in charge' do
            expect(result.payload[:denied_tools]).to be_empty
            expect(result.payload[:ask_tools]).to be_empty
            expect(result.payload[:pre_approved_tools]).not_to include('gitlab_manage_pipeline')
          end

          it 'keeps every catalog name it emits without a catalog' do
            expect(result.payload[:pre_approved_tools]).to include(*baseline_payload[:pre_approved_tools])
          end
        end

        context 'with a deny rule on a capability whose MCP spelling differs' do
          before do
            create(:ai_tool_rule, namespace: namespace, tool_name: 'get_work_item_notes', web_access: :deny)
          end

          it 'denies both spellings, so the rule reaches the MCP transport too' do
            expect(result.payload[:denied_tools])
              .to include('get_work_item_notes', 'gitlab_get_workitem_notes')
          end

          it 'leaves the read privilege and the other read tools alone' do
            expect(result.payload[:agent_privileges])
              .to include(::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_ONLY_GITLAB)
            expect(result.payload[:denied_tools]).not_to include('get_issue')
          end
        end

        context 'with a deny rule on an MCP-only tool' do
          before do
            create(:ai_tool_rule, namespace: namespace, tool_name: 'search', web_access: :deny)
          end

          it 'denies the prefixed spelling the Duo Workflow Service uses' do
            expect(result.payload[:denied_tools]).to include('gitlab_search')
          end

          it 'does not withdraw the read privilege group' do
            expect(result.payload[:pre_approved_agent_privileges])
              .to include(::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_ONLY_GITLAB)
          end
        end

        context 'when the namespace opted into fail-closed on the background surface' do
          let(:surface) { :background }

          before do
            stub_feature_flags(duo_workflow_background_fail_closed: namespace)
            allow(mcp_tools).to receive(:action_type_for).with('search').and_return(:read)
            allow(mcp_tools).to receive(:action_type_for).with('manage_pipeline').and_return(:destroy)
            allow(mcp_tools).to receive(:spellings_for).with('create_issue').and_return(['gitlab_create_issue'])
          end

          it 'denies un-ruled MCP tools that would prompt, and their catalog twins', :aggregate_failures do
            expect(result.payload[:denied_tools]).to include('gitlab_manage_pipeline', 'gitlab_create_issue')
            expect(result.payload[:denied_tools]).not_to include('gitlab_search')
          end

          it 'keeps the MCP privilege pre-approved for read-only MCP tools' do
            expect(result.payload[:pre_approved_agent_privileges])
              .to include(::Ai::DuoWorkflows::Workflow::AgentPrivileges::RUN_MCP_TOOLS)
          end

          context 'with a background allow rule on an MCP-only tool' do
            before do
              create(:ai_tool_rule, namespace: namespace, tool_name: 'manage_pipeline', background_access: :allow)
            end

            it 'keeps the tool allowed' do
              expect(result.payload[:denied_tools]).not_to include('gitlab_manage_pipeline')
            end
          end
        end

        context 'when the namespace opted into fail-closed and the surface is web' do
          before do
            stub_feature_flags(duo_workflow_background_fail_closed: namespace)
            allow(mcp_tools).to receive(:action_type_for).with('search').and_return(:read)
            allow(mcp_tools).to receive(:action_type_for).with('manage_pipeline').and_return(:destroy)
          end

          it 'does not fail closed on MCP tools' do
            expect(result.payload[:denied_tools]).not_to include('gitlab_manage_pipeline')
          end
        end

        context 'with an ask rule on an MCP-only tool' do
          before do
            create(:ai_tool_rule, namespace: namespace, tool_name: 'search', web_access: :ask)
          end

          it 'asks for the prefixed spelling and does not pre-approve it' do
            expect(result.payload[:ask_tools]).to include('gitlab_search')
            expect(result.payload[:pre_approved_tools]).not_to include('gitlab_search')
          end
        end

        context 'with an allow rule on a destructive MCP-only tool' do
          before do
            create(:ai_tool_rule, namespace: namespace, tool_name: 'manage_pipeline', web_access: :allow)
          end

          it 'pre-approves the prefixed spelling' do
            expect(result.payload[:pre_approved_tools]).to include('gitlab_manage_pipeline')
          end

          it 'does not grant the MCP privilege group' do
            expect(result.payload[:pre_approved_agent_privileges])
              .not_to include(::Ai::DuoWorkflows::Workflow::AgentPrivileges::RUN_MCP_TOOLS)
          end
        end

        context 'with a project rule stricter than the namespace rule' do
          let_it_be(:project) { create(:project, group: namespace) }

          subject(:service) do
            described_class.new(namespace: namespace, surface: surface, project: project)
          end

          before do
            create(:ai_tool_rule, namespace: namespace, tool_name: 'search', web_access: :allow)
            create(:ai_tool_rule, namespace: namespace, project: project, tool_name: 'search',
              web_access: :deny)
          end

          it 'lets the project deny win over the namespace allow' do
            expect(result.payload[:denied_tools]).to include('gitlab_search')
            expect(result.payload[:pre_approved_tools]).not_to include('gitlab_search')
          end
        end
      end
    end
  end

  describe '#permission_for' do
    let(:surface) { ::Ai::ToolRules::GovernanceSurface::LOCAL }
    let(:tool_name) { 'create_issue' }

    let(:registry_default) { ::Ai::ToolRules::Registry.default_permission_of(tool_name) }

    context 'when the rule is stored under the tool\'s catalog name' do
      let_it_be(:mcp_namespace) { create(:group) }

      before do
        create(:ai_tool_rule, namespace: mcp_namespace, tool_name: 'get_work_item_notes', local_access: :deny)
      end

      subject(:service) do
        described_class.new(namespace: mcp_namespace, surface: ::Ai::ToolRules::GovernanceSurface::LOCAL)
      end

      it 'applies it to the name the tool is served under' do
        expect(service.permission_for('get_workitem_notes')).to eq(::Ai::ToolRules::Permissions::DENY)
      end

      it 'applies it to the catalog name itself' do
        expect(service.permission_for('get_work_item_notes')).to eq(::Ai::ToolRules::Permissions::DENY)
      end
    end

    context 'when a twin-governed tool has no rule' do
      let_it_be(:mcp_namespace) { create(:group) }

      subject(:service) do
        described_class.new(namespace: mcp_namespace, surface: ::Ai::ToolRules::GovernanceSurface::LOCAL)
      end

      it 'takes the default of the catalog twin, so a read stays pre-approved', :aggregate_failures do
        %w[get_merge_request_diffs get_merge_request_notes get_workitem_notes list_merge_requests]
          .each do |served_name|
          expect(service.permission_for(served_name)).to eq(::Ai::ToolRules::Permissions::ALLOW)
        end
      end

      it 'keeps the most restrictive twin default for a write tool' do
        expect(service.permission_for('save_merge_request')).to eq(::Ai::ToolRules::Permissions::ASK)
      end
    end

    context 'without any rule' do
      it 'falls back to the registry default' do
        expect(service.permission_for(tool_name)).to eq(registry_default)
      end
    end

    context 'with a rule for this surface' do
      before do
        create(:ai_tool_rule, namespace: namespace, tool_name: tool_name, local_access: :deny)
      end

      it 'returns the rule permission' do
        expect(service.permission_for(tool_name)).to eq('deny')
      end
    end

    context 'with a rule written only for another surface' do
      before do
        create(:ai_tool_rule, namespace: namespace, tool_name: tool_name, web_access: :deny)
      end

      it 'leaves the tool on its default so the other surface cannot govern this one' do
        expect(service.permission_for(tool_name)).to eq(registry_default)
      end
    end

    context 'with a project rule' do
      let_it_be(:project) { create(:project, group: namespace) }

      subject(:service) { described_class.new(namespace: namespace, surface: surface, project: project) }

      it 'applies the more restrictive of the namespace and project rules' do
        create(:ai_tool_rule, namespace: namespace, tool_name: tool_name, local_access: :ask)
        create(:ai_tool_rule, namespace: namespace, project: project, tool_name: tool_name, local_access: :deny)

        expect(service.permission_for(tool_name)).to eq('deny')
      end
    end

    context 'with preloaded rules' do
      let_it_be(:project) { create(:project, group: namespace) }
      let_it_be(:other_project) { create(:project, group: namespace) }

      let(:rules) { ::Ai::ToolRule.within_namespace(namespace.id).to_a }

      subject(:service) { described_class.new(namespace: namespace, surface: surface, project: project, rules: rules) }

      before do
        create(:ai_tool_rule, namespace: namespace, tool_name: tool_name, local_access: :ask)
        create(:ai_tool_rule, namespace: namespace, project: other_project, tool_name: tool_name, local_access: :deny)
      end

      it 'resolves from the preloaded rules without querying them again' do
        service

        expect { service.permission_for(tool_name) }.not_to exceed_query_limit(0).for_model(::Ai::ToolRule)
      end

      it 'applies only the namespace rules and the rules of its own project' do
        expect(service.permission_for(tool_name)).to eq('ask')
      end

      it 'applies a deny on its own project' do
        create(:ai_tool_rule, namespace: namespace, project: project, tool_name: tool_name, local_access: :deny)

        expect(service.permission_for(tool_name)).to eq('deny')
      end
    end

    context 'with an MCP-only tool' do
      let(:mcp_only_tool) { 'get_mcp_server_version' }
      let(:action_type) { :read }

      let(:mcp_tools) do
        instance_double(
          Ai::ToolRules::GovernedMcpTools,
          empty?: false,
          rulable_names: [mcp_only_tool],
          action_type_for: action_type,
          identities_for: []
        )
      end

      before do
        allow(Ai::ToolRules::GovernedMcpTools).to receive(:for).with(namespace).and_return(mcp_tools)
      end

      it 'allows a read-only tool on its annotation alone' do
        expect(service.permission_for(mcp_only_tool)).to eq(::Ai::ToolRules::Permissions::ALLOW)
      end

      context 'when the tool is destructive' do
        let(:action_type) { :destroy }

        it 'asks rather than allowing' do
          expect(service.permission_for(mcp_only_tool)).to eq(::Ai::ToolRules::Permissions::ASK)
        end
      end

      it 'lets an explicit rule override the annotation-derived default' do
        create(:ai_tool_rule, namespace: namespace, tool_name: mcp_only_tool, local_access: :deny)

        expect(service.permission_for(mcp_only_tool)).to eq('deny')
      end
    end

    it 'resolves the rules and the MCP catalog once across repeated lookups' do
      expect(::Ai::ToolRule).to receive(:for_namespace).once.and_call_original
      expect(::Ai::ToolRules::GovernedMcpTools).to receive(:for).once.and_call_original

      3.times { service.permission_for(tool_name) }
    end
  end

  describe '#first_party_verdicts' do
    let_it_be(:project) { create(:project, namespace: namespace) }

    let(:surface) { ::Ai::ToolRules::GovernanceSurface::LOCAL }

    subject(:service) { described_class.new(namespace: namespace, surface: surface, project: project) }

    before do
      stub_feature_flags(duo_cli_first_party_tools: namespace)
    end

    it 'merges namespace and project rules, most restrictive first' do
      create(:ai_tool_rule, namespace: namespace, tool_name: 'mcp__duo__review', local_access: :ask)
      create(:ai_tool_rule, namespace: namespace, project: project, tool_name: 'mcp__duo__review', local_access: :deny)

      expect(service.first_party_verdicts).to eq('mcp__duo__review' => 'deny')
    end

    it 'falls back to the default without a rule' do
      expect(service.first_party_verdicts).to eq('mcp__duo__review' => 'allow')
    end

    it 'returns nothing, without loading rules, when the flag is off for the root group' do
      stub_feature_flags(duo_cli_first_party_tools: false)

      expect(::Ai::ToolRule).not_to receive(:for_namespace)
      expect(service.first_party_verdicts).to eq({})
    end
  end

  describe 'with the paying group of the acting user', :saas_gitlab_com_subscriptions do
    let_it_be(:user) { create(:user) }
    let_it_be(:paying) { create(:group) }
    let_it_be(:project) { create(:project, namespace: namespace) }

    let(:privileges) { ::Ai::DuoWorkflows::Workflow::AgentPrivileges }
    let(:governing_namespace) { paying }

    subject(:service) { described_class.new(namespace: namespace, surface: surface, project: project, user: user) }

    before do
      allow(::Ai::UserAuthorizer).to receive(:for).with(user)
        .and_return(instance_double(::Ai::UserAuthorizer, governing_namespace: governing_namespace))
    end

    context 'when each group denies a different tool' do
      before do
        create(:ai_tool_rule, namespace: namespace, tool_name: 'create_merge_request', web_access: :deny)
        create(:ai_tool_rule, namespace: paying, tool_name: 'run_command', web_access: :deny)
      end

      it 'denies both and pre-approves neither', :aggregate_failures do
        expect(result.payload[:denied_tools]).to include('create_merge_request', 'run_command')
        expect(result.payload[:pre_approved_tools]).not_to include('create_merge_request', 'run_command')
      end

      it 'keeps only privileges both groups grant' do
        expect(result.payload[:agent_privileges]).not_to include(privileges::RUN_COMMANDS)
      end

      context 'when the user is paid for by the project\'s own group' do
        let(:governing_namespace) { namespace }

        it 'applies only that group\'s rules', :aggregate_failures do
          expect(result.payload[:denied_tools]).to include('create_merge_request')
          expect(result.payload[:denied_tools]).not_to include('run_command')
        end
      end

      context 'when the flag is off for the paying group' do
        before do
          stub_feature_flags(duo_tool_governance_paying_group: namespace)
        end

        it 'applies only the project group\'s rules' do
          expect(result.payload[:denied_tools]).not_to include('run_command')
        end
      end

      context 'without a user' do
        subject(:service) { described_class.new(namespace: namespace, surface: surface, project: project) }

        it 'applies only the project group\'s rules' do
          expect(result.payload[:denied_tools]).not_to include('run_command')
        end
      end
    end

    context 'when the paying group fails to resolve' do
      before do
        allow(service).to receive(:paying_group_resolution)
          .and_return(double(execute_for_own_group: ServiceResponse.error(message: 'paying failed')))
      end

      it 'returns the error instead of dropping the paying group\'s rules' do
        expect(result.message).to eq('paying failed')
      end
    end

    context 'when the paying group allows a tool the project asks for' do
      before do
        create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :ask)
        create(:ai_tool_rule, namespace: paying, tool_name: 'create_issue', web_access: :allow)
      end

      it 'keeps the ask', :aggregate_failures do
        expect(result.payload[:ask_tools]).to include('create_issue')
        expect(result.payload[:pre_approved_tools]).not_to include('create_issue')
      end
    end

    context 'when the project is in a personal namespace' do
      let_it_be(:personal_project) { create(:project, namespace: create(:namespace)) }

      subject(:service) do
        described_class.new(
          namespace: personal_project.namespace, surface: surface, project: personal_project, user: user
        )
      end

      before do
        create(:ai_tool_rule, namespace: paying, tool_name: 'run_command', web_access: :deny)
      end

      it 'applies the paying group\'s rules' do
        expect(result.payload[:denied_tools]).to include('run_command')
      end
    end

    context 'on the background surface' do
      let(:surface) { :background }

      context 'when only the paying group fails closed' do
        before do
          stub_feature_flags(duo_workflow_background_fail_closed: paying)
        end

        it 'denies un-ruled write tools by the paying group\'s default', :aggregate_failures do
          expect(result.payload[:denied_tools]).to include('edit_file')
          expect(result.payload[:agent_privileges]).not_to include(privileges::READ_WRITE_FILES)
        end
      end

      context 'when only the project\'s group governs background flows' do
        before do
          stub_feature_flags(duo_workflow_background_tool_governance: namespace)
          create(:ai_tool_rule, namespace: paying, tool_name: 'run_command', web_access: :deny,
            background_access: :allow)
        end

        it 'resolves the paying group on its web rules' do
          expect(result.payload[:denied_tools]).to include('run_command')
        end
      end
    end

    context 'when only the project\'s group has the messaging surface' do
      let(:surface) { ::Ai::ToolRules::GovernanceSurface::MESSAGING }

      before do
        stub_feature_flags(duo_tool_governance_messaging_surface: namespace)
        create(:ai_tool_rule, namespace: paying, tool_name: 'run_command', web_access: :allow,
          messaging_access: :deny)
      end

      it 'resolves the paying group on its web rules' do
        expect(result.payload[:denied_tools]).not_to include('run_command')
      end

      context 'when the paying group has it too' do
        before do
          stub_feature_flags(duo_tool_governance_messaging_surface: [namespace, paying])
        end

        it 'applies the paying group\'s messaging rules' do
          expect(result.payload[:denied_tools]).to include('run_command')
        end
      end
    end

    context 'when only the project\'s group governs local sessions' do
      let(:surface) { :ide }

      before do
        stub_feature_flags(duo_workflow_local_tool_governance: namespace)
        create(:ai_tool_rule, namespace: namespace, tool_name: 'run_command', local_access: :deny)
        create(:ai_tool_rule, namespace: paying, tool_name: 'create_merge_request', local_access: :deny)
      end

      it 'keeps the project group\'s rules and skips the paying group', :aggregate_failures do
        expect(result.payload[:denied_tools]).to include('run_command')
        expect(result.payload[:denied_tools]).not_to include('create_merge_request')
      end
    end

    context 'when the project\'s own surface is ungoverned' do
      let(:surface) { ::Ai::ToolRules::GovernanceSurface::UNGOVERNED }

      before do
        allow(::Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)
      end

      it 'returns the ungoverned error without resolving the paying group' do
        expect(described_class).to receive(:new).once.and_call_original

        expect(service.execute.reason).to eq(:ungoverned_surface)
      end
    end
  end

  describe '.strictest' do
    it 'combines two payloads, most restrictive wins', :aggregate_failures do
      combined = described_class.strictest(
        { pre_approved_tools: %w[a b], ask_tools: %w[c], denied_tools: %w[d], agent_privileges: [1, 2],
          pre_approved_agent_privileges: [1, 2],
          first_party_tools: { 'x' => 'allow', 'y' => 'ask' }, default_ask_tools: %w[e f] },
        { pre_approved_tools: %w[a], ask_tools: %w[b d], denied_tools: %w[g], agent_privileges: [2, 3],
          pre_approved_agent_privileges: [3],
          first_party_tools: { 'x' => 'deny', 'y' => 'allow' }, default_ask_tools: %w[f] }
      )

      expect(combined).to eq(
        pre_approved_tools: %w[a], ask_tools: %w[c b], denied_tools: %w[d g], agent_privileges: [2],
        pre_approved_agent_privileges: [],
        first_party_tools: { 'x' => 'deny', 'y' => 'ask' }, default_ask_tools: %w[f]
      )
    end

    it 'adds no keys that neither payload has' do
      expect(described_class.strictest({ denied_tools: [] }, { denied_tools: %w[a] }).keys).to eq([:denied_tools])
    end
  end
end
