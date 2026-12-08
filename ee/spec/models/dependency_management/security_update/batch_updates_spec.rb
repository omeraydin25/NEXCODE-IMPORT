# frozen_string_literal: true

require 'spec_helper'

RSpec.describe DependencyManagement::SecurityUpdate::BatchUpdates, feature_category: :dependency_management do
  let_it_be(:project) { create(:project) }

  describe '.enabled?' do
    it 'is true when the flag is on and the configuration opts in' do
      expect(described_class.enabled?(project: project, configuration: { batch_updates: true })).to be(true)
    end

    it 'is false when the flag is off' do
      stub_feature_flags(dependency_management_batch_updates: false)

      expect(described_class.enabled?(project: project, configuration: { batch_updates: true })).to be(false)
    end

    it 'is false when the configuration does not opt in' do
      expect(described_class.enabled?(project: project, configuration: { batch_updates: false })).to be(false)
      expect(described_class.enabled?(project: project, configuration: {})).to be(false)
    end

    it 'reads a preset without batch_updates as off' do
      configuration =
        Security::ScanProfiles::Configuration::Defaults::TriageAndRemediation::CONSERVATIVE[:sbom_ingested][:auto_remediation]

      expect(described_class.enabled?(project: project, configuration: configuration)).to be(false)
    end
  end
end
