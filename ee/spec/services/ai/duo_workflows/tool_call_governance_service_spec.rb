# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::ToolCallGovernanceService, feature_category: :duo_agent_platform do
  let_it_be(:session_group) { create(:group) }
  let_it_be(:session_project) { create(:project, group: session_group) }
  let_it_be(:target_group) { create(:group) }
  let_it_be(:target_project) { create(:project, group: target_group) }
  let_it_be(:private_project) { create(:project, :private) }
  let_it_be(:user) { create(:user, developer_of: [session_group, target_group]) }

  let(:workflow) do
    create(:duo_workflows_workflow, :agentic_chat, environment: :web, project: session_project, user: user)
  end

  let(:tool_name) { 'create_work_item' }
  let(:arguments) { { project_id: target_project.full_path, title: 'A' } }
  let(:tool_call_args) { arguments.to_json }

  subject(:payload) do
    described_class.new(
      workflow: workflow, current_user: user, tool_name: tool_name, tool_call_args: tool_call_args
    ).execute.payload
  end

  def rule(container, permission, tool: tool_name)
    project = container if container.is_a?(Project)

    Ai::ToolRule.find_or_initialize_by(namespace: container.root_ancestor, project: project, tool_name: tool)
      .update!(web_access: permission)
  end

  before do
    rule(session_group, :allow)
  end

  it 'denies a call whose target project in another top-level group denies the tool' do
    rule(target_group, :deny)

    expect(payload).to eq(
      permission: 'deny',
      governing_container: target_project,
      message: "create_work_item is denied by the AI tool rules of #{target_project.full_path}."
    )
  end

  it 'denies by a project-level rule on the target' do
    rule(target_group, :allow)
    rule(target_project, :deny)

    expect(payload).to include(permission: 'deny', governing_container: target_project)
  end

  it 'allows a call whose target allows the tool' do
    rule(target_group, :allow)

    expect(payload).to eq(permission: 'allow', governing_container: nil, message: nil)
  end

  it 'keeps the session verdict when the target is looser' do
    rule(session_group, :ask)
    rule(target_group, :allow)

    expect(payload[:permission]).to eq('ask')
  end

  it "returns ALLOW for a target that asks, so the target's rules cannot be probed" do
    rule(target_group, :ask)

    expect(payload).to eq(permission: 'allow', governing_container: nil, message: nil)
  end

  it 'keeps ASK when it comes from the session, even if a target also asks' do
    rule(session_group, :ask)
    rule(target_group, :ask)

    expect(payload[:permission]).to eq('ask')
  end

  it 'denies when one target asks and another denies, naming the one that denies' do
    other_group = create(:group, developers: user)
    rule(target_group, :ask)
    rule(other_group, :deny)
    arguments.replace(project_id: target_project.id, group_id: other_group.id)

    expect(payload).to include(permission: 'deny', governing_container: other_group)
  end

  it "returns the session verdict for a read tool, ignoring the target's rules" do
    rule(session_group, :allow, tool: 'get_work_item')
    rule(target_group, :deny, tool: 'get_work_item')

    expect(described_class.new(
      workflow: workflow, current_user: user, tool_name: 'get_work_item', tool_call_args: tool_call_args
    ).execute.payload).to eq(permission: 'allow', governing_container: nil, message: nil)
  end

  it 'reads the target from a URL' do
    rule(target_group, :deny)
    arguments.replace(url: Gitlab::Routing.url_helpers.project_url(target_project))

    expect(payload[:permission]).to eq('deny')
  end

  it 'takes the strictest of several targets' do
    other_group = create(:group, developers: user)
    rule(target_group, :allow)
    rule(other_group, :deny)
    arguments.replace(project_id: target_project.id, group_id: other_group.id)

    expect(payload).to include(permission: 'deny', governing_container: other_group)
  end

  it 'judges a group target by its own rules, not by projects under it' do
    rule(target_group, :allow)
    rule(target_project, :deny)
    arguments.replace(group_id: target_group.full_path)

    expect(payload[:permission]).to eq('allow')
  end

  it 'behaves like the session claim for a target in the session group with no rules of its own' do
    arguments.replace(project_id: create(:project, group: session_group).id)

    expect(payload[:permission]).to eq('allow')
  end

  it 'applies the surface the session claim uses' do
    create(:ai_tool_rule, namespace: target_group, tool_name: tool_name, web_access: :allow, local_access: :deny)
    workflow.update!(environment: :ide)

    expect(payload[:permission]).to eq('deny')
  end

  context 'when the session is classified' do
    let(:workflow) do
      create(:duo_workflows_workflow, user: user, project: session_project, environment: environment,
        execution_mode: execution_mode, workflow_definition: 'developer/v1')
    end

    before do
      create(:ai_tool_rule, namespace: target_group, tool_name: tool_name, web_access: :allow,
        local_access: :allow, background_access: :allow).update!(denied_column => :deny)
    end

    context 'when it is client-executed with a web environment' do
      let(:environment) { :web }
      let(:execution_mode) { :client }
      let(:denied_column) { :local_access }

      it "applies the target's local rules" do
        expect(payload).to include(permission: 'deny', governing_container: target_project)
      end
    end

    context 'when it runs in the background with a client-asserted ide environment' do
      let(:environment) { :ide }
      let(:execution_mode) { :background }
      let(:denied_column) { :background_access }

      it "applies the target's Background rules even with local governance off" do
        stub_feature_flags(duo_workflow_local_tool_governance: false)

        expect(payload).to include(permission: 'deny', governing_container: target_project)
      end
    end
  end

  context 'when the session is a Slack assistant session' do
    let(:workflow) do
      create(:duo_workflows_workflow, user: user, project: session_project, environment: :ambient,
        source_type: :slack,
        workflow_definition: Ai::Catalog::FoundationalFlow.slack_assistant_v1.foundational_flow_reference)
    end

    before do
      create(:ai_tool_rule, namespace: target_group, tool_name: tool_name, web_access: :allow,
        messaging_access: :deny)
    end

    it "applies the target's External agents rules" do
      expect(payload).to include(permission: 'deny', governing_container: target_project)
    end

    it 'applies the web rules of a target whose top-level group has no External agents column' do
      stub_feature_flags(duo_tool_governance_messaging_surface: session_group)

      expect(payload[:permission]).to eq('allow')
    end

    it "applies the target's External agents rules when only the target has the column" do
      stub_feature_flags(duo_tool_governance_messaging_surface: target_group)

      expect(payload).to include(permission: 'deny', governing_container: target_project)
    end
  end

  context 'when the session is a Developer flow' do
    let(:workflow) do
      create(:duo_workflows_workflow, user: user, project: session_project, environment: :ambient,
        workflow_definition: 'developer/v1')
    end

    before do
      Ai::ToolRule.find_by!(namespace: session_group, tool_name: tool_name).update!(background_access: :allow)
      create(:ai_tool_rule, namespace: target_group, tool_name: tool_name, web_access: :allow,
        background_access: :deny)
    end

    it "applies the target's Background rules when only the target has the column" do
      stub_feature_flags(duo_workflow_background_tool_governance: target_group)

      expect(payload).to include(permission: 'deny', governing_container: target_project)
    end

    it 'applies the web rules of a target whose top-level group has no Background column' do
      stub_feature_flags(duo_workflow_background_tool_governance: session_group)

      expect(payload[:permission]).to eq('allow')
    end
  end

  context 'when the target is not readable' do
    let(:arguments) { { project_id: private_project.id, title: 'A' } }

    before do
      rule(private_project.root_ancestor, :deny)
    end

    it 'ignores it and denies the write as unresolved, without naming it' do
      expect(payload).to eq(
        permission: 'deny',
        governing_container: nil,
        message: 'create_work_item must name a project or group you can access, by its URL, path, or ID, ' \
          'so that its AI tool rules can be checked.'
      )
    end

    it 'answers the same as for a target that does not exist' do
      missing = described_class.new(
        workflow: workflow, current_user: user, tool_name: tool_name,
        tool_call_args: { project_id: non_existing_record_id }.to_json
      ).execute.payload

      expect(missing).to eq(payload)
    end

    it 'ignores it next to a readable target' do
      rule(target_group, :allow)
      arguments.replace(project_id: target_project.id, group_id: private_project.namespace.id)

      expect(payload[:permission]).to eq('allow')
    end
  end

  context 'when the call names no target' do
    let(:arguments) { { title: 'A' } }

    it 'denies a write' do
      expect(payload).to include(permission: 'deny', governing_container: nil)
    end

    it 'denies a tool the registry does not know' do
      expect(described_class.new(
        workflow: workflow, current_user: user, tool_name: 'some_new_tool', tool_call_args: tool_call_args
      ).execute.payload[:permission]).to eq('deny')
    end

    it 'falls back to the session verdict for a read' do
      rule(session_group, :allow, tool: 'get_work_item')

      expect(described_class.new(
        workflow: workflow, current_user: user, tool_name: 'get_work_item', tool_call_args: tool_call_args
      ).execute.payload[:permission]).to eq('allow')
    end
  end

  it 'denies a write whose arguments are not a JSON object' do
    expect(described_class.new(
      workflow: workflow, current_user: user, tool_name: tool_name, tool_call_args: 'not json'
    ).execute.payload[:permission]).to eq('deny')
  end

  it 'denies a write whose arguments are a JSON list, not an object' do
    rule(target_group, :allow)

    expect(described_class.new(
      workflow: workflow, current_user: user, tool_name: tool_name,
      tool_call_args: [{ project_id: target_project.id }].to_json
    ).execute.payload[:permission]).to eq('deny')
  end

  context 'when the denying container is not readable' do
    let(:workflow) do
      create(:duo_workflows_workflow, :agentic_chat, environment: :web, project: private_project, user: user)
    end

    before do
      rule(private_project.root_ancestor, :deny)
      rule(target_group, :allow)
    end

    it 'denies without naming it' do
      expect(payload).to eq(
        permission: 'deny', governing_container: nil, message: 'create_work_item is denied by AI tool rules.'
      )
    end
  end

  it 'denies a write that names a list of targets, without looking any of them up', :aggregate_failures do
    rule(target_group, :allow)
    arguments.replace(project_id: [target_project.id] * 50)

    recorder = ActiveRecord::QueryRecorder.new { payload }

    expect(payload[:permission]).to eq('deny')
    expect(recorder.log.grep(/FROM "projects"/)).to be_empty
  end

  context 'when the target top-level group has local governance off' do
    before do
      workflow.update!(environment: :ide)
      stub_feature_flags(duo_workflow_local_tool_governance: session_group)
      create(:ai_tool_rule, namespace: target_group, tool_name: tool_name, local_access: :deny)
    end

    it 'does not apply its local rules, as its own sessions do not' do
      expect(payload[:permission]).to eq('ask')
    end
  end

  context 'when the session is ungoverned' do
    before do
      stub_feature_flags(duo_workflow_local_tool_governance: false)
      workflow.update!(environment: :ide)
      rule(target_group, :deny)
    end

    it 'allows without resolving the targets' do
      expect(Ai::DuoWorkflows::ToolCallTargetResolver).not_to receive(:new)

      expect(payload[:permission]).to eq('allow')
    end
  end

  context 'when duo_workflow_target_tool_governance is disabled' do
    before do
      stub_feature_flags(duo_workflow_target_tool_governance: false)
      rule(target_group, :deny)
    end

    it 'allows without resolving the targets' do
      expect(Ai::DuoWorkflows::ToolCallTargetResolver).not_to receive(:new)

      expect(payload).to eq(permission: 'allow', governing_container: nil, message: nil)
    end
  end

  context 'when duo_workflow_target_tool_governance is enabled only for another top-level group' do
    before do
      stub_feature_flags(duo_workflow_target_tool_governance: target_group)
      rule(target_group, :deny)
    end

    it 'reads the flag on the session top-level group' do
      expect(payload[:permission]).to eq('allow')
    end
  end
end
