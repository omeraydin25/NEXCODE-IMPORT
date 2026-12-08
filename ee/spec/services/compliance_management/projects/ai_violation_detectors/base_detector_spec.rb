# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ComplianceManagement::Projects::AiViolationDetectors::BaseDetector,
  feature_category: :compliance_management do
  let(:audit_event) { AuditEvents::AiAuditEvent.new(details: { tool_name: 'run_command' }) }

  it 'requires subclasses to define .candidate?' do
    expect { described_class.candidate?(audit_event) }.to raise_error(Gitlab::AbstractMethodError)
  end

  it 'reads no details keys by default' do
    expect(described_class.details_keys).to eq([])
  end

  it 'requires subclasses to define #violation?' do
    detector_class = Class.new(described_class) do
      def self.candidate?(_audit_event)
        true
      end
    end

    expect { detector_class.new(build_stubbed(:project), nil, audit_event).detect_violations }
      .to raise_error(Gitlab::AbstractMethodError)
  end

  it 'returns the details with string keys', :aggregate_failures do
    expect(described_class.details_of(audit_event)).to eq('tool_name' => 'run_command')
    expect(described_class.details_of(AuditEvents::AiAuditEvent.new)).to eq({})
  end
end
