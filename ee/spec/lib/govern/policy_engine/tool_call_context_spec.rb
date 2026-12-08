# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::ToolCallContext, feature_category: :ai_governance do
  let_it_be(:parent_group) { create(:group) }
  let_it_be(:group) { create(:group, parent: parent_group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:actor) { create(:user) }

  let(:trigger) { 'ai_agent.before_tool_call' }
  let(:command_tool_call) do
    {
      'harness' => 'claude_code',
      'session_id' => 'session-1',
      'tool' => { 'name' => 'Bash', 'facet' => 'command' },
      'command' => { 'raw' => 'rm -rf build' }
    }
  end

  def build_for(tool_call, for_project: project)
    described_class.build(project: for_project, trigger: trigger, actor: actor, tool_call: tool_call)
  end

  it 'builds the shared envelope with the agent and the tool call', :aggregate_failures, :freeze_time do
    context = build_for(command_tool_call)

    expect(context).to include(
      'schema_version' => '1-0-0',
      'evaluated_at' => Time.current.iso8601,
      'trigger' => trigger,
      'actor' => "users/#{actor.id}",
      'organization' => { 'id' => "organizations/#{project.organization_id}" },
      'agent' => { 'harness' => 'claude_code', 'session_id' => 'session-1' },
      'tool' => { 'name' => 'Bash', 'facet' => 'command' },
      'command' => { 'raw' => 'rm -rf build' }
    )
    expect(context['project']).to eq(
      'id' => project.id,
      'full_path' => project.full_path,
      'personal' => false,
      'archived' => false,
      'namespace_id' => project.namespace_id
    )
  end

  it 'reports a project archived through an ancestor group as archived' do
    archived_group = create(:group)
    archived_project = create(:project, group: create(:group, parent: archived_group))
    archived_group.update!(archived: true)

    expect(build_for(command_tool_call, for_project: archived_project).dig('project', 'archived')).to be(true)
  end

  it 'lists every ancestor group, sorted, for scopes that match on groups' do
    expect(build_for(command_tool_call)['groups']).to eq([parent_group.id, group.id].sort)
  end

  it 'lists the project\'s compliance framework ids, sorted, for scopes that match on frameworks' do
    framed_project = create(:project, group: group)
    frameworks = [create(:compliance_framework, namespace: parent_group),
      create(:compliance_framework, :sox, namespace: parent_group)]
    frameworks.each do |framework|
      create(:compliance_framework_project_setting, project: framed_project, compliance_management_framework: framework)
    end

    expect(build_for(command_tool_call, for_project: framed_project)['compliance_frameworks'])
      .to eq(frameworks.map(&:id).sort)
  end

  it 'lists no compliance frameworks for a project outside every framework' do
    expect(build_for(command_tool_call)['compliance_frameworks']).to eq([])
  end

  context 'with a personal project' do
    let_it_be(:personal_project) { create(:project) }

    it 'reports no groups and marks the project personal', :aggregate_failures do
      context = build_for(command_tool_call, for_project: personal_project)

      expect(context['groups']).to eq([])
      expect(context.dig('project', 'personal')).to be(true)
    end
  end

  context 'when the request carries objects for other facets' do
    let(:tool_call) do
      command_tool_call.merge(
        'tool' => { 'name' => 'Read', 'facet' => 'file' },
        'file' => { 'operation' => 'read', 'path' => '/repo/.env' }
      )
    end

    it 'keeps only the object matching the facet', :aggregate_failures do
      context = build_for(tool_call)

      expect(context['file']).to eq('operation' => 'read', 'path' => '/repo/.env')
      expect(context).not_to have_key('command')
    end
  end

  describe 'file path cleaning' do
    {
      '/repo/../Users/dev/.ssh/id_rsa' => '/Users/dev/.ssh/id_rsa',
      '/Users/dev//.ssh/id_rsa' => '/Users/dev/.ssh/id_rsa',
      '/Users/dev/./.ssh/' => '/Users/dev/.ssh',
      '~/.ssh/../.aws/credentials' => '~/.aws/credentials'
    }.each do |sent_path, evaluated_path|
      it "evaluates #{sent_path} as #{evaluated_path}" do
        tool_call = command_tool_call.except('command').merge(
          'tool' => { 'name' => 'Read', 'facet' => 'file' },
          'file' => { 'operation' => 'read', 'path' => sent_path }
        )

        expect(build_for(tool_call)['file']).to eq('operation' => 'read', 'path' => evaluated_path)
      end
    end
  end

  it 'includes the MCP object for the mcp facet' do
    tool_call = command_tool_call.except('command').merge(
      'tool' => { 'name' => 'mcp__github__create_issue', 'facet' => 'mcp' },
      'mcp' => { 'server' => 'github', 'tool' => 'create_issue' }
    )

    expect(build_for(tool_call)['mcp']).to eq('server' => 'github', 'tool' => 'create_issue')
  end

  it 'includes no facet object for the other facet', :aggregate_failures do
    context = build_for(command_tool_call.merge('tool' => { 'name' => 'WebFetch', 'facet' => 'other' }))

    expect(context.keys).not_to include('command', 'file', 'mcp')
  end
end
