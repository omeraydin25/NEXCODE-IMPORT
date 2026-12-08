# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Govern::PolicyPlatform::Protobuf, feature_category: :security_policy_management do
  describe '.enum' do
    it 'upcases and prefixes a value' do
      expect(described_class.enum('warn', 'MODE_')).to eq(:MODE_WARN)
    end

    it 'maps a blank value to UNSPECIFIED', :aggregate_failures do
      expect(described_class.enum(nil, 'MODE_')).to eq(:MODE_UNSPECIFIED)
      expect(described_class.enum('', 'MODE_')).to eq(:MODE_UNSPECIFIED)
    end
  end

  describe '.wire' do
    it 'strips the prefix and downcases' do
      expect(described_class.wire(:LIFECYCLE_STATE_ACTIVE, 'LIFECYCLE_STATE_')).to eq('active')
    end

    it 'returns nil for UNSPECIFIED' do
      expect(described_class.wire(:MODE_UNSPECIFIED, 'MODE_')).to be_nil
    end

    it 'raises EngineError for a value the stubs do not know' do
      expect { described_class.wire(7, 'MODE_') }
        .to raise_error(Govern::PolicyPlatform::EngineError, 'unknown MODE_* enum value 7')
    end
  end

  describe '.time' do
    it 'converts a timestamp' do
      time = Time.utc(2026, 12, 2, 10, 30)

      expect(described_class.time(::Google::Protobuf::Timestamp.from_time(time))).to eq(time)
    end

    it 'returns nil for an unset timestamp' do
      expect(described_class.time(nil)).to be_nil
    end
  end
end
