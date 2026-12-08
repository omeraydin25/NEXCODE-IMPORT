# frozen_string_literal: true

require 'spec_helper'

RSpec.describe AuditEvents::AiAuditEvents::ComplianceViolationScheduler, feature_category: :compliance_management do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:user) { create(:user) }
  let_it_be(:workflow) { create(:duo_workflows_workflow, project: project, user: user) }
  let_it_be(:framework) { create(:compliance_framework, namespace: group) }
  let_it_be(:requirement) { create(:compliance_requirement, namespace: group, framework: framework) }
  let_it_be(:control) do
    create(:compliance_requirements_control, compliance_requirement: requirement,
      name: 'delete_tools_require_approval',
      expression: { operator: '=', field: 'delete_tools_require_approval', value: true }.to_json)
  end

  let(:worker) { ComplianceManagement::AiAuditEventViolationDetectionWorker }
  let(:created_at) { Time.utc(2026, 12, 1, 10, 0, 0, 123456) }
  let(:details) do
    { 'tool_name' => 'run_command', 'approval_source' => 'preapproved_config', 'tool_args' => { 'a' => 1 } }
  end

  let(:attributes) do
    {
      cloud_event_id: SecureRandom.uuid,
      event_name: 'ai_tool_invoked',
      created_at: created_at,
      author_id: user.id,
      project_id: project.id,
      workflow_id: workflow.id,
      ip_address: '127.0.0.1',
      details: details
    }
  end

  let(:audit_event) { AuditEvents::AiAuditEvent.new(attributes) }

  subject(:execute) { described_class.new([audit_event]).execute }

  before_all do
    create(:compliance_framework_project_setting, project: project, compliance_management_framework: framework)
  end

  before do
    stub_licensed_features(project_level_compliance_violations_report: true)
  end

  it 'schedules detection with the event fields detectors need' do
    expect(worker).to receive(:perform_async).with(project.id, [{
      'cloud_event_id' => audit_event.cloud_event_id,
      'event_name' => 'ai_tool_invoked',
      'author_id' => user.id,
      'project_id' => project.id,
      'workflow_id' => workflow.id,
      'created_at' => '2026-12-01T10:00:00.123456Z',
      'ip_address' => '127.0.0.1',
      'details' => { 'tool_name' => 'run_command', 'approval_source' => 'preapproved_config' }
    }]) do |_project_id, serialized_events|
      expect(serialized_events).to param_containing_valid_native_json_types
    end

    execute
  end

  context 'when the event has no IP address' do
    let(:attributes) { super().merge(ip_address: nil) }

    it 'schedules detection without one' do
      expect(worker).to receive(:perform_async).with(project.id, [hash_including('ip_address' => nil)])

      execute
    end
  end

  context 'when the call was made under a composite identity' do
    let(:details) do
      super().merge('human_author_id' => user.id, 'human_author_name' => user.name,
        'human_author_username' => user.username)
    end

    it 'passes on the person behind it, for the violation event' do
      expect(worker).to receive(:perform_async).with(project.id, [hash_including(
        'details' => {
          'tool_name' => 'run_command', 'approval_source' => 'preapproved_config',
          'human_author_id' => user.id, 'human_author_name' => user.name, 'human_author_username' => user.username
        }
      )])

      execute
    end
  end

  it 'schedules one job per project' do
    other_event = AuditEvents::AiAuditEvent.new(attributes.merge(cloud_event_id: SecureRandom.uuid))

    expect(worker).to receive(:perform_async).with(project.id, an_object_having_attributes(size: 2)).once

    described_class.new([audit_event, other_event]).execute
  end

  it 'counts the scheduled events' do
    expect(described_class::SCHEDULED_COUNTER).to receive(:increment).with({}, 1)

    execute
  end

  shared_examples 'does not schedule detection' do
    it 'does not schedule detection' do
      expect(worker).not_to receive(:perform_async)

      execute
    end
  end

  context 'when a person approved the call' do
    let(:details) { { 'tool_name' => 'run_command', 'approval_source' => 'user_explicit' } }

    it_behaves_like 'does not schedule detection'
  end

  context 'when the call has no approval source' do
    let(:details) { { 'tool_name' => 'run_command' } }

    it_behaves_like 'does not schedule detection'
  end

  context 'when the event type has no compliance controls' do
    let(:attributes) { super().merge(event_name: 'ai_tool_response_received') }

    it_behaves_like 'does not schedule detection'
  end

  context 'when the event type has no audit event type definition' do
    let(:attributes) { super().merge(event_name: 'ai_event_without_a_type_definition') }

    it_behaves_like 'does not schedule detection'
  end

  context 'when the event has no workflow, as for MCP server and external agent events' do
    let(:attributes) { super().merge(workflow_id: nil, ai_governance_session_id: 1) }

    it_behaves_like 'does not schedule detection'
  end

  context 'when the event is not project-scoped' do
    let(:attributes) { super().merge(project_id: nil, namespace_id: group.id) }

    it_behaves_like 'does not schedule detection'
  end

  context 'when the event id is not a UUID' do
    let(:attributes) { super().merge(cloud_event_id: 'not-a-uuid') }

    it_behaves_like 'does not schedule detection'
  end

  context 'when the project does not exist' do
    let(:attributes) { super().merge(project_id: non_existing_record_id) }

    it_behaves_like 'does not schedule detection'

    it 'counts the skip' do
      expect(described_class::SKIPPED_COUNTER).to receive(:increment).with({ reason: :project_not_found }, 1)

      execute
    end
  end

  context 'when the feature flag is disabled' do
    before do
      stub_feature_flags(ai_compliance_violation_detection: false)
    end

    it_behaves_like 'does not schedule detection'

    it 'counts the skip' do
      expect(described_class::SKIPPED_COUNTER).to receive(:increment).with({ reason: :feature_flag_disabled }, 1)

      execute
    end
  end

  context 'when the project is not licensed for the violations report' do
    before do
      stub_licensed_features(project_level_compliance_violations_report: false)
    end

    it_behaves_like 'does not schedule detection'

    it 'counts the skip' do
      expect(described_class::SKIPPED_COUNTER).to receive(:increment).with({ reason: :unlicensed }, 1)

      execute
    end
  end

  context 'when no framework of the project has the control' do
    let_it_be(:other_project) { create(:project, group: group) }

    let(:attributes) { super().merge(project_id: other_project.id) }

    it 'schedules detection without querying the controls, which the retrying job checks' do
      expect(ComplianceManagement::ComplianceFramework::ComplianceRequirementsControl)
        .not_to receive(:grouped_by_project)
      expect(worker).to receive(:perform_async).with(other_project.id, anything)

      execute
    end
  end
end
