# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ComplianceManagement::Projects::AiViolationDetectors::DeleteToolsRequireApprovalDetector,
  feature_category: :compliance_management do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:workflow) { create(:duo_workflows_workflow, project: project) }
  let_it_be(:framework) { create(:compliance_framework, namespace: group) }
  let_it_be(:requirement) { create(:compliance_requirement, namespace: group, framework: framework) }
  let_it_be(:control) do
    create(:compliance_requirements_control, compliance_requirement: requirement,
      name: 'delete_tools_require_approval',
      expression: { operator: '=', field: 'delete_tools_require_approval', value: true }.to_json)
  end

  let(:event_name) { 'ai_tool_invoked' }
  let(:details) { { 'tool_name' => 'run_command', 'approval_source' => 'preapproved_config' } }
  let(:audit_event) do
    AuditEvents::AiAuditEvent.new(
      cloud_event_id: SecureRandom.uuid,
      event_name: event_name,
      created_at: Time.current,
      author_id: workflow.user_id,
      project_id: project.id,
      workflow_id: workflow.id,
      details: details
    )
  end

  subject(:detect_violations) { described_class.new(project, control, audit_event).detect_violations }

  describe '.candidate?' do
    it 'is true for a tool call that configuration let run' do
      expect(described_class.candidate?(audit_event)).to be(true)
    end

    where(approval_source: %w[user_explicit pretooluse_hook session_approval auto_mode unknown(9)] + [nil])

    with_them do
      let(:details) { { 'tool_name' => 'run_command', 'approval_source' => approval_source } }

      it 'is false' do
        expect(described_class.candidate?(audit_event)).to be(false)
      end
    end

    context 'for another event' do
      let(:event_name) { 'ai_tool_response_received' }

      it 'is false' do
        expect(described_class.candidate?(audit_event)).to be(false)
      end
    end

    context 'without a tool name' do
      let(:details) { { 'approval_source' => 'preapproved_config' } }

      it 'is false' do
        expect(described_class.candidate?(audit_event)).to be(false)
      end
    end

    context 'with symbol keys in the details' do
      let(:details) { { tool_name: 'run_command', approval_source: 'preapproved_config' } }

      it 'is true' do
        expect(described_class.candidate?(audit_event)).to be(true)
      end
    end

    context 'when the tool name is not a string' do
      where(tool_name: [123, %w[run_command], { 'name' => 'run_command' }])

      with_them do
        let(:details) { { 'tool_name' => tool_name, 'approval_source' => 'preapproved_config' } }

        it 'is false' do
          expect(described_class.candidate?(audit_event)).to be(false)
        end
      end
    end

    context 'for a built-in tool that is not Delete-category' do
      let(:details) { { 'tool_name' => 'create_file_with_contents', 'approval_source' => 'preapproved_config' } }

      it 'is false, without loading the namespace catalog' do
        expect(Ai::ToolRules::GovernedMcpTools).not_to receive(:for)

        expect(described_class.candidate?(audit_event)).to be(false)
      end
    end

    context 'for an MCP tool, which needs the namespace catalog to classify' do
      let(:details) { { 'tool_name' => 'gitlab_get_merge_request', 'approval_source' => 'preapproved_config' } }

      it 'is true' do
        expect(described_class.candidate?(audit_event)).to be(true)
      end
    end

    it 'drops only built-in tools the detector would not count' do
      Ai::ToolRules::Registry.all_tool_names.each do |tool_name|
        event = AuditEvents::AiAuditEvent.new(audit_event.attributes.merge(
          'details' => { 'tool_name' => tool_name, 'approval_source' => 'preapproved_config' }
        ))
        next if described_class.candidate?(event)

        expect(described_class.new(project, control, event).send(:violation?)).to be(false), tool_name
      end
    end
  end

  describe '#detect_violations' do
    where(:tool_name, :violation) do
      [
        ['run_command', true],
        ['run_git_command', true],
        ['gitlab_accept_merge_request', true],
        ['create_file_with_contents', false],
        ['read_file', false],
        ['an_unknown_tool', false]
      ]
    end

    with_them do
      let(:details) { { 'tool_name' => tool_name, 'approval_source' => 'preapproved_config' } }

      it 'creates a violation only for a Delete-category tool' do
        expect { detect_violations }
          .to change { ComplianceManagement::Projects::ComplianceViolation.count }.by(violation ? 1 : 0)
      end
    end

    it 'returns the violation linked to the event', :aggregate_failures do
      violation = detect_violations

      expect(violation).to be_persisted
      expect(violation).to have_attributes(
        audit_event_cloud_id: audit_event.cloud_event_id,
        audit_event_table_name: 'ai_audit_events',
        workflow_id: workflow.id,
        compliance_control: control
      )
    end

    it 'returns the existing violation on a second run' do
      first = detect_violations

      expect(described_class.new(project, control, audit_event).detect_violations).to eq(first)
    end

    it 'returns the existing violation with its control, so naming the control needs no query', :aggregate_failures do
      detect_violations
      existing = described_class.new(project, control, audit_event).detect_violations

      expect(existing.association(:compliance_control)).to be_loaded
      expect(existing).not_to be_changed
      expect { existing.compliance_control.name }.not_to exceed_query_limit(0)
    end

    context 'when a person approved the call' do
      let(:details) { { 'tool_name' => 'run_command', 'approval_source' => 'user_explicit' } }

      it 'does not create a violation' do
        expect(detect_violations).to be_nil
      end
    end

    context 'when another job creates the violation between the lookup and the insert' do
      let!(:other_jobs_violation) do
        create(:project_compliance_violation, :ai_audit_event, project: project, namespace: project.namespace,
          compliance_control: control, audit_event_cloud_id: audit_event.cloud_event_id, workflow_id: workflow.id)
      end

      before do
        lookups = 0
        allow(ComplianceManagement::Projects::ComplianceViolation).to receive(:find_for_ai_audit_event)
          .and_wrap_original do |method, *args|
            lookups += 1
            lookups == 1 ? nil : method.call(*args)
          end
      end

      it 'returns the other job\'s violation' do
        expect { expect(detect_violations).to eq(other_jobs_violation) }
          .not_to change { ComplianceManagement::Projects::ComplianceViolation.count }
      end
    end
  end

  describe 'agreement with the delete_tools_require_approval control' do
    it 'classifies every governed tool as the control does' do
      mcp_tools = Ai::ToolRules::GovernedMcpTools.for(project.root_ancestor)
      control_delete_tools = ComplianceManagement::ComplianceRequirements::ProjectFields
        .send(:delete_category_tool_names, mcp_tools)
      tool_call_names = Ai::Governance::ToolCallNames.new(project)

      (Ai::ToolRules::Registry.all_tool_names + mcp_tools.rulable_names).each do |tool_name|
        resolved = tool_call_names.resolve(tool_name)
        detector_counts_it = resolved[:governed] && resolved[:action_type] == :destroy

        expect(detector_counts_it).to eq(control_delete_tools.include?(tool_name)), tool_name
      end
    end
  end
end
