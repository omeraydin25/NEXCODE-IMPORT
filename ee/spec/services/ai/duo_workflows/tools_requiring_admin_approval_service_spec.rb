# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::Ai::DuoWorkflows::ToolsRequiringAdminApprovalService, feature_category: :duo_agent_platform do
  describe '#execute' do
    subject(:tool_names) { described_class.new(workflow: workflow).execute }

    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group) }
    let_it_be(:user) { create(:user, maintainer_of: project) }

    let(:workflow) { create(:duo_workflows_workflow, project: project, user: user, environment: :web) }

    it 'returns nothing when no rule applies' do
      expect(tool_names).to be_empty
    end

    it 'returns the tools an admin set to Ask or Deny' do
      create(:ai_tool_rule, namespace: group, tool_name: 'run_command', web_access: :ask)
      create(:ai_tool_rule, namespace: group, tool_name: 'create_merge_request', web_access: :deny)
      create(:ai_tool_rule, namespace: group, tool_name: 'read_file', web_access: :allow)

      # A deny also covers the GitLab MCP spelling of the tool.
      expect(tool_names).to contain_exactly('run_command', 'create_merge_request', 'gitlab_save_merge_request')
    end

    it "includes the tools the workflow user's paying group sets to Ask" do
      paying = create(:group)
      allow(::Ai::ToolRules::PayingGroup).to receive(:for).and_call_original
      allow(::Ai::ToolRules::PayingGroup).to receive(:for).with(user: user, container: group).and_return(paying)
      create(:ai_tool_rule, namespace: paying, tool_name: 'run_command', web_access: :ask)

      expect(tool_names).to contain_exactly('run_command')
    end

    it 'includes a project rule on the workflow project' do
      create(:ai_tool_rule, namespace: group, project: project, tool_name: 'run_command', web_access: :ask)

      expect(tool_names).to contain_exactly('run_command')
    end

    context 'when the workflow runs on a local surface' do
      let(:workflow) { create(:duo_workflows_workflow, project: project, user: user, environment: :ide) }

      it 'returns the tools an admin set to Ask for local access' do
        create(:ai_tool_rule, namespace: group, tool_name: 'run_command', web_access: :allow, local_access: :ask)

        expect(tool_names).to contain_exactly('run_command')
      end
    end

    context 'when a background run was sent with a local environment' do
      let(:workflow) do
        create(:duo_workflows_workflow, project: project, user: user, environment: :ide, execution_mode: :background)
      end

      it 'returns the tools an admin set to Ask for web access, matching the token' do
        create(:ai_tool_rule, namespace: group, tool_name: 'run_command', web_access: :ask, local_access: :allow)

        expect(tool_names).to contain_exactly('run_command')
      end
    end

    context 'when the workflow is a Slack assistant session' do
      let(:workflow) do
        create(:duo_workflows_workflow, project: project, user: user, environment: :ambient,
          workflow_definition: 'slack_assistant/v1', source_type: :slack)
      end

      it 'returns the tools set to Ask or Deny for External surfaces for GitLab Duo', :aggregate_failures do
        create(:ai_tool_rule, namespace: group, tool_name: 'run_command', web_access: :ask, messaging_access: :allow)
        create(:ai_tool_rule, namespace: group, tool_name: 'create_merge_request', web_access: :allow,
          messaging_access: :ask)
        create(:ai_tool_rule, namespace: group, tool_name: 'update_issue', web_access: :ask)

        expect(tool_names).to contain_exactly('create_merge_request', 'gitlab_save_merge_request', 'update_issue')
      end
    end

    context 'when the workflow runs on a surface that is not governed' do
      let(:workflow) { create(:duo_workflows_workflow, project: project, user: user, environment: :ide) }

      before do
        create(:ai_tool_rule, namespace: group, tool_name: 'run_command', web_access: :ask, local_access: :ask)
        stub_feature_flags(duo_workflow_local_tool_governance: false)
      end

      it 'returns nothing' do
        expect(tool_names).to be_empty
      end
    end

    context 'when the workflow has no project or namespace' do
      before do
        allow(workflow).to receive(:resource_parent).and_return(nil)
      end

      it 'returns nothing' do
        expect(tool_names).to be_empty
      end
    end

    context 'when resolution fails' do
      before do
        allow_next_instance_of(::Ai::ToolRules::ResolutionService) do |service|
          allow(service).to receive(:execute).and_return(ServiceResponse.error(message: 'failed'))
        end
      end

      it 'raises, so no saved approval can answer for a tool' do
        expect { tool_names }.to raise_error(Ai::ToolRules::ResolutionService::UnresolvedError)
      end
    end
  end
end
