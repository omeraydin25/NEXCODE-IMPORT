# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ComplianceManagement::Projects::AiViolationDetectors::Registry,
  feature_category: :compliance_management do
  let(:delete_tools_detector) do
    ComplianceManagement::Projects::AiViolationDetectors::DeleteToolsRequireApprovalDetector
  end

  describe '.detector_for' do
    it 'returns the detector of a control' do
      expect(described_class.detector_for('delete_tools_require_approval')).to eq(delete_tools_detector)
      expect(described_class.detector_for(:delete_tools_require_approval)).to eq(delete_tools_detector)
    end

    it 'returns nil for a control without a detector' do
      expect(described_class.detector_for('minimum_approvals_required_2')).to be_nil
    end
  end

  describe '.detectors_for' do
    it 'returns the detectors of the controls that have one' do
      expect(described_class.detectors_for(%w[minimum_approvals_required_2 delete_tools_require_approval]))
        .to eq([delete_tools_detector])
    end
  end

  describe '.details_keys' do
    it 'returns the details keys the detectors read' do
      expect(described_class.details_keys).to contain_exactly('tool_name', 'approval_source')
    end
  end

  describe 'DETECTORS' do
    it 'only maps controls that exist' do
      controls = ComplianceManagement::ComplianceFramework::Controls::Registry

      expect(described_class::DETECTORS.keys).to all(satisfy { |name| controls.find_by_name(name).present? })
    end

    it 'maps every control listed on an AI audit event type' do
      ai_event_controls = AuditEvents::AiAuditEvent::ALLOWED_EVENT_NAMES.flat_map do |event_name|
        Array(Gitlab::Audit::Type::Definition.get(event_name)&.compliance_controls)
      end

      expect(described_class::DETECTORS.keys).to include(*ai_event_controls)
    end
  end
end
