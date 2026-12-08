# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ComplianceManagement::Projects::AiViolationDetectionService, feature_category: :compliance_management do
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

  let(:cloud_event_id) { SecureRandom.uuid }
  let(:tool_name) { 'run_command' }
  let(:serialized_events) do
    [{
      'cloud_event_id' => cloud_event_id,
      'event_name' => 'ai_tool_invoked',
      'author_id' => user.id,
      'project_id' => project.id,
      'workflow_id' => workflow.id,
      'created_at' => '2026-12-01T10:00:00.123456Z',
      'ip_address' => '127.0.0.1',
      'details' => { 'tool_name' => tool_name, 'approval_source' => 'preapproved_config' }
    }]
  end

  subject(:execute) { described_class.new(project, serialized_events).execute }

  before_all do
    create(:compliance_framework_project_setting, project: project, compliance_management_framework: framework)
  end

  before do
    stub_licensed_features(project_level_compliance_violations_report: true)
  end

  it 'creates a violation linked to the AI audit event', :aggregate_failures do
    expect { execute }.to change { ComplianceManagement::Projects::ComplianceViolation.count }.by(1)

    violation = ComplianceManagement::Projects::ComplianceViolation.last
    expect(violation).to have_attributes(
      project: project,
      namespace_id: project.namespace_id,
      compliance_control: control,
      audit_event_id: nil,
      audit_event_table_name: 'ai_audit_events',
      audit_event_cloud_id: cloud_event_id,
      audit_event_created_at: Time.utc(2026, 12, 1, 10, 0, 0, 123456),
      workflow_id: workflow.id,
      status: 'detected'
    )
  end

  it 'does not create a second violation for the same event and control' do
    execute

    expect { described_class.new(project, serialized_events).execute }
      .not_to change { ComplianceManagement::Projects::ComplianceViolation.count }
  end

  it 'counts only new violations' do
    expect(described_class::VIOLATIONS_COUNTER).to receive(:increment)
      .with(control: 'delete_tools_require_approval').once

    execute
    described_class.new(project, serialized_events).execute
  end

  it 'creates violations only for the events whose controls have a detector, in a mixed batch' do
    other_events = %w[ai_event_without_a_type_definition merge_request_merged].map do |event_name|
      serialized_events.first.merge('cloud_event_id' => SecureRandom.uuid, 'event_name' => event_name)
    end

    expect { described_class.new(project, serialized_events + other_events).execute }
      .to change { ComplianceManagement::Projects::ComplianceViolation.count }.by(1)
  end

  it 'creates one violation per violating call' do
    second_call = serialized_events.first.merge('cloud_event_id' => SecureRandom.uuid)

    expect { described_class.new(project, serialized_events + [second_call]).execute }
      .to change { ComplianceManagement::Projects::ComplianceViolation.count }.by(2)
  end

  it 'records all the violations as AI audit events in one write' do
    second_call = serialized_events.first.merge('cloud_event_id' => SecureRandom.uuid)

    expect(ComplianceManagement::Projects::AiViolationAuditEventService).to receive(:new)
      .once.with(contain_exactly(
        [an_instance_of(ComplianceManagement::Projects::ComplianceViolation),
          having_attributes(cloud_event_id: cloud_event_id)],
        [an_instance_of(ComplianceManagement::Projects::ComplianceViolation),
          having_attributes(cloud_event_id: second_call['cloud_event_id'])]
      )).and_call_original

    described_class.new(project, serialized_events + [second_call]).execute
  end

  it 'records the AI audit event again for an existing violation, so a retry cannot lose it' do
    execute
    violation = ComplianceManagement::Projects::ComplianceViolation.last

    expect(ComplianceManagement::Projects::AiViolationAuditEventService).to receive(:new)
      .with([[violation, having_attributes(cloud_event_id: cloud_event_id)]]).and_call_original

    described_class.new(project, serialized_events).execute
  end

  context 'when another framework of the project has the same control' do
    let_it_be(:other_framework) { create(:compliance_framework, namespace: group, name: 'Other framework') }
    let_it_be(:other_requirement) do
      create(:compliance_requirement, namespace: group, framework: other_framework)
    end

    let_it_be(:other_control) do
      create(:compliance_requirements_control, compliance_requirement: other_requirement,
        name: 'delete_tools_require_approval',
        expression: { operator: '=', field: 'delete_tools_require_approval', value: true }.to_json)
    end

    before_all do
      create(:compliance_framework_project_setting, project: project, compliance_management_framework: other_framework)
    end

    it 'creates a violation for each control' do
      expect { execute }.to change { ComplianceManagement::Projects::ComplianceViolation.count }.by(2)
    end
  end

  context 'when the tool is not a Delete-category tool' do
    let(:tool_name) { 'create_file_with_contents' }

    it 'does not create a violation' do
      expect { execute }.not_to change { ComplianceManagement::Projects::ComplianceViolation.count }
    end
  end

  context 'when the feature flag is disabled' do
    before do
      stub_feature_flags(ai_compliance_violation_detection: false)
    end

    it 'does not create a violation' do
      expect { execute }.not_to change { ComplianceManagement::Projects::ComplianceViolation.count }
    end
  end

  context 'when the project is not licensed for the violations report' do
    before do
      stub_licensed_features(project_level_compliance_violations_report: false)
    end

    it 'does not create a violation' do
      expect { execute }.not_to change { ComplianceManagement::Projects::ComplianceViolation.count }
    end
  end

  context 'when the project has no matching control' do
    let_it_be(:other_project) { create(:project, group: group) }

    it 'does not create a violation' do
      expect { described_class.new(other_project, serialized_events).execute }
        .not_to change { ComplianceManagement::Projects::ComplianceViolation.count }
    end

    it 'counts the skip on its own counter, not the scheduler\'s', :aggregate_failures do
      expect(described_class::SKIPPED_COUNTER).to receive(:increment).with({ reason: :no_matching_control }, 1)
      expect(AuditEvents::AiAuditEvents::ComplianceViolationScheduler::SKIPPED_COUNTER).not_to receive(:increment)

      described_class.new(other_project, serialized_events).execute
    end
  end

  context 'when the control comes from a CSP framework, owned by another top-level group' do
    let_it_be(:csp_group) { create(:group) }
    let_it_be(:csp_project) { create(:project, group: group) }
    let_it_be(:csp_framework) { create(:compliance_framework, namespace: csp_group, name: 'CSP framework') }
    let_it_be(:csp_requirement) { create(:compliance_requirement, namespace: csp_group, framework: csp_framework) }

    before_all do
      create(:compliance_requirements_control, compliance_requirement: csp_requirement,
        name: 'delete_tools_require_approval',
        expression: { operator: '=', field: 'delete_tools_require_approval', value: true }.to_json)
      create(:compliance_framework_project_setting, project: csp_project,
        compliance_management_framework: csp_framework)
    end

    subject(:execute) { described_class.new(csp_project, serialized_events).execute }

    it 'skips it without an error, since a violation cannot use another namespace\'s control', :aggregate_failures do
      expect(described_class::SKIPPED_COUNTER).to receive(:increment).with({ reason: :csp_framework_controls_only }, 1)
      expect(Gitlab::ErrorTracking).not_to receive(:track_exception)

      expect { execute }.not_to change { ComplianceManagement::Projects::ComplianceViolation.count }
    end

    context 'when the project also has its own framework with the control' do
      before_all do
        create(:compliance_framework_project_setting, project: csp_project, compliance_management_framework: framework)
      end

      it 'creates a violation for its own control only' do
        expect { execute }.to change { ComplianceManagement::Projects::ComplianceViolation.count }.by(1)

        expect(ComplianceManagement::Projects::ComplianceViolation.last.compliance_control).to eq(control)
      end
    end
  end

  context 'when the project only has other controls' do
    let_it_be(:other_project) { create(:project, group: group) }
    let_it_be(:other_framework) { create(:compliance_framework, namespace: group, name: 'Unrelated framework') }
    let_it_be(:other_requirement) do
      create(:compliance_requirement, namespace: group, framework: other_framework)
    end

    before_all do
      create(:compliance_requirements_control, compliance_requirement: other_requirement,
        name: 'scanner_sast_running',
        expression: { operator: '=', field: 'scanner_sast_running', value: true }.to_json)
      create(:compliance_framework_project_setting, project: other_project,
        compliance_management_framework: other_framework)
    end

    it 'does not create a violation' do
      expect { described_class.new(other_project, serialized_events).execute }
        .not_to change { ComplianceManagement::Projects::ComplianceViolation.count }
    end

    it 'counts the skip as no matching control' do
      expect(described_class::SKIPPED_COUNTER).to receive(:increment).with({ reason: :no_matching_control }, 1)

      described_class.new(other_project, serialized_events).execute
    end
  end

  context 'when the event type has no audit event type definition' do
    let(:serialized_events) do
      super().map { |event| event.merge('event_name' => 'ai_event_without_a_type_definition') }
    end

    it 'does not create a violation' do
      expect { execute }.not_to change { ComplianceManagement::Projects::ComplianceViolation.count }
    end
  end

  context 'when a detector fails' do
    let(:error) { StandardError.new('detector failed') }
    let(:second_call) { serialized_events.first.merge('cloud_event_id' => SecureRandom.uuid) }

    before do
      call_count = 0
      allow_next_instances_of(ComplianceManagement::Projects::AiViolationDetectors::DeleteToolsRequireApprovalDetector,
        2) do |detector|
        allow(detector).to receive(:detect_violations).and_wrap_original do |method|
          call_count += 1
          raise error if call_count == 1

          method.call
        end
      end
    end

    it 'runs the other detectors, tracks the error and raises it so the job is retried', :aggregate_failures do
      expect(Gitlab::ErrorTracking).to receive(:track_exception)
        .with(error, project_id: project.id, control_id: control.id, cloud_event_id: cloud_event_id)

      expect { described_class.new(project, serialized_events + [second_call]).execute }
        .to raise_error(error)
        .and change { ComplianceManagement::Projects::ComplianceViolation.count }.by(1)
    end

    it 'still records the violations the other detectors raised' do
      allow(Gitlab::ErrorTracking).to receive(:track_exception)

      expect(ComplianceManagement::Projects::AiViolationAuditEventService).to receive(:new)
        .with([[an_instance_of(ComplianceManagement::Projects::ComplianceViolation),
          having_attributes(cloud_event_id: second_call['cloud_event_id'])]]).and_call_original

      expect { described_class.new(project, serialized_events + [second_call]).execute }.to raise_error(error)
    end
  end
end
