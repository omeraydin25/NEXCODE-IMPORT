# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ComplianceManagement::Projects::AiViolationAuditEventService, feature_category: :compliance_management do
  let_it_be(:project) { create(:project, :in_group) }
  let_it_be(:user) { create(:user) }
  let_it_be(:workflow) { create(:duo_workflows_workflow, project: project, user: user) }
  let_it_be(:control) do
    create(:compliance_requirements_control, namespace: project.root_namespace,
      name: 'delete_tools_require_approval',
      expression: { operator: '=', field: 'delete_tools_require_approval', value: true }.to_json)
  end

  let_it_be(:violation) do
    create(:project_compliance_violation, :ai_audit_event,
      project: project, namespace: project.namespace, compliance_control: control, workflow_id: workflow.id)
  end

  let(:triggering_event) do
    AuditEvents::AiAuditEvent.new(
      cloud_event_id: violation.audit_event_cloud_id,
      event_name: 'ai_tool_invoked',
      created_at: Time.utc(2026, 12, 1, 10, 0, 0, 123000),
      author_id: user.id,
      project_id: project.id,
      workflow_id: workflow.id,
      ip_address: '127.0.0.1',
      details: { 'tool_name' => 'run_command', 'approval_source' => 'preapproved_config' }
    )
  end

  subject(:execute) { described_class.new([[violation, triggering_event]]).execute }

  before do
    allow(Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(false)
    allow(AuditEvents::AiAuditEvents::Settings).to receive(:storage_enabled?).and_return(true)
  end

  it 'stores an AI audit event for the violation in the same session', :aggregate_failures do
    expect { execute }.to change { AuditEvents::AiAuditEvent.count }.by(1)

    event = AuditEvents::AiAuditEvent.last
    expect(event).to have_attributes(
      event_name: 'ai_compliance_violation_detected',
      created_at: Time.utc(2026, 12, 1, 10, 0, 0, 124000),
      author_id: user.id,
      project_id: project.id,
      workflow_id: workflow.id,
      details: {
        'compliance_violation_id' => violation.id,
        'compliance_control' => 'delete_tools_require_approval',
        'compliance_control_id' => control.id,
        'tool_name' => 'run_command',
        'approval_source' => 'preapproved_config',
        'triggering_event_id' => triggering_event.cloud_event_id,
        'triggering_event_name' => 'ai_tool_invoked'
      }
    )
    expect(event.ip_address.to_s).to eq('127.0.0.1')
    expect(Gitlab::UUID.uuid?(event.cloud_event_id)).to be(true)
  end

  it 'stores one event when it runs again' do
    execute

    expect { described_class.new([[violation, triggering_event]]).execute }
      .not_to change { AuditEvents::AiAuditEvent.count }
  end

  it 'keeps the person behind a composite identity, as on the tool call' do
    triggering_event.details = triggering_event.details.merge(
      'human_author_id' => user.id, 'human_author_name' => user.name, 'human_author_username' => user.username
    )

    execute

    expect(AuditEvents::AiAuditEvent.last.details).to include(
      'human_author_id' => user.id, 'human_author_name' => user.name, 'human_author_username' => user.username
    )
  end

  context 'with several violations' do
    let_it_be(:other_violation) do
      create(:project_compliance_violation, :ai_audit_event,
        project: project, namespace: project.namespace, compliance_control: control, workflow_id: workflow.id)
    end

    let(:other_event) do
      AuditEvents::AiAuditEvent.new(
        triggering_event.attributes.merge('cloud_event_id' => other_violation.audit_event_cloud_id)
      )
    end

    it 'stores an event for each in one write' do
      expect(AuditEvents::AiAuditEvents::WriteService).to receive(:new)
        .once.with(contain_exactly(
          having_attributes(details: hash_including('compliance_violation_id' => violation.id)),
          having_attributes(details: hash_including('compliance_violation_id' => other_violation.id))
        )).and_call_original

      expect { described_class.new([[violation, triggering_event], [other_violation, other_event]]).execute }
        .to change { AuditEvents::AiAuditEvent.count }.by(2)
    end
  end

  it 'writes nothing without violations' do
    expect(AuditEvents::AiAuditEvents::WriteService).not_to receive(:new)

    described_class.new([]).execute
  end

  context 'when the project has the control the event names' do
    before do
      create(:compliance_framework_project_setting, project: project,
        compliance_management_framework: control.compliance_requirement.framework)
      stub_licensed_features(project_level_compliance_violations_report: true)
    end

    it 'schedules detection for a pre-approved tool call, so the setup can schedule' do
      expect(ComplianceManagement::AiAuditEventViolationDetectionWorker).to receive(:perform_async).once

      AuditEvents::AiAuditEvents::WriteService.new([
        AuditEvents::AiAuditEvent.new(triggering_event.attributes.merge('cloud_event_id' => SecureRandom.uuid))
      ]).execute
    end

    it 'does not schedule violation detection for its own event' do
      expect(ComplianceManagement::AiAuditEventViolationDetectionWorker).not_to receive(:perform_async)

      execute
    end
  end
end
