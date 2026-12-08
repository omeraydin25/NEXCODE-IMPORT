# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanProfiles::Configuration::CiTags, feature_category: :security_testing_configuration do
  describe '.build' do
    it 'returns the configured tags' do
      expect(described_class.build({ 'runner_tags' => %w[docker large] })).to eq(%w[docker large])
    end

    it 'returns nil when no tags are configured', :aggregate_failures do
      expect(described_class.build({})).to be_nil
      expect(described_class.build({ runner_tags: [] })).to be_nil
    end

    it 'drops only the unsafe tags' do
      tags = ['docker', 'a,b', '$RUNNER_TAG', '%RUNNER_TAG%', '', ' ', 1, nil, 'a' * 256, 'large']

      expect(described_class.build({ runner_tags: tags })).to eq(%w[docker large])
    end

    it 'returns nil when every tag is unsafe or tags is not a list', :aggregate_failures do
      expect(described_class.build({ runner_tags: ['$RUNNER_TAG', 'a,b'] })).to be_nil
      expect(described_class.build({ runner_tags: 'docker' })).to be_nil
    end
  end
end
