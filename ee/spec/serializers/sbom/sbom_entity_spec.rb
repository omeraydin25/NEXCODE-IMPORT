# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sbom::SbomEntity, feature_category: :dependency_management do
  let(:metadata) { build(:ci_reports_sbom_metadata) }
  let(:components) { build_list(:ci_reports_sbom_component, 5).map { |c| to_hashie_mash(c, licenses) } }
  let(:report) { build(:ci_reports_sbom_report, :with_metadata, metadata: metadata, components: components) }
  let(:licenses) do
    [
      { name: "MIT", spdx_identifier: "MIT" },
      { name: "BSD-3-Clause", spdx_identifier: "BSD-3-Clause" }
    ]
  end

  let(:separate) { false }

  subject { described_class.new(report, separate_component_group_and_name: separate).as_json }

  it 'has sbom attributes' do
    expect(subject).to include(:bomFormat, :specVersion, :serialNumber, :version, :metadata)
  end

  it 'has sbom components attributes' do
    expect(subject[:components].first.keys.sort).to include(:name, :purl, :type, :version)
  end

  context 'with a known license type' do
    let(:licenses) do
      [
        { name: "MIT", spdx_identifier: "MIT" },
        { name: "BSD-3-Clause", spdx_identifier: "BSD-3-Clause" }
      ]
    end

    it 'has sbom licenses attributes' do
      expect(subject[:components].first.keys.sort).to include(:licenses, :name, :purl, :type, :version)
      expect(subject[:components].first[:licenses]).to eq(
        [
          { license: { id: "MIT", url: "https://spdx.org/licenses/MIT.html" } },
          { license: { id: "BSD-3-Clause", url: "https://spdx.org/licenses/BSD-3-Clause.html" } }
        ]
      )
    end
  end

  context 'with an unknown license type' do
    let(:licenses) do
      [
        { name: "unknown", spdx_identifier: "unknown" },
        { name: "BSD-3-Clause", spdx_identifier: "BSD-3-Clause" }
      ]
    end

    it 'has sbom licenses attributes' do
      expect(subject[:components].first.keys.sort).to include(:licenses, :name, :purl, :type, :version)
      expect(subject[:components].first[:licenses]).to eq(
        [
          { license: { name: "unknown" } },
          { license: { id: "BSD-3-Clause", url: "https://spdx.org/licenses/BSD-3-Clause.html" } }
        ]
      )
    end
  end

  describe 'with incomplete or problematic license data' do
    license_test_cases = [
      {
        title: 'valid ID, custom name',
        license_data: [{ name: "Some License", spdx_identifier: "Apache-2.0" }],
        expected_licenses: [{ license: { id: "Apache-2.0", url: "https://spdx.org/licenses/Apache-2.0.html" } }]
      },

      {
        title: 'unknown ID, unknown name',
        license_data: [{ name: "unknown", spdx_identifier: "unknown" }],
        expected_licenses: [{ license: { name: "unknown" } }]
      },

      {
        title: 'nil ID, custom name',
        license_data: [{ name: "Some License", spdx_identifier: nil }],
        expected_licenses: [{ license: { name: "Some License" } }]
      },

      {
        title: 'empty ID, custom name',
        license_data: [{ name: "Some License", spdx_identifier: "" }],
        expected_licenses: [{ license: { name: "Some License" } }]
      },

      {
        title: 'unknown ID, custom name',
        license_data: [{ name: "Some License", spdx_identifier: "unknown" }],
        expected_licenses: [{ license: { name: "Some License" } }]
      },

      {
        title: 'valid ID, nil name',
        license_data: [{ name: nil, spdx_identifier: "Apache-2.0" }],
        expected_licenses: [{ license: { id: "Apache-2.0", url: "https://spdx.org/licenses/Apache-2.0.html" } }]
      },

      {
        title: 'valid ID, empty name',
        license_data: [{ name: "", spdx_identifier: "Apache-2.0" }],
        expected_licenses: [{ license: { id: "Apache-2.0", url: "https://spdx.org/licenses/Apache-2.0.html" } }]
      },

      {
        title: 'valid ID, unknown name',
        license_data: [{ name: "unknown", spdx_identifier: "Apache-2.0" }],
        expected_licenses: [{ license: { id: "Apache-2.0", url: "https://spdx.org/licenses/Apache-2.0.html" } }]
      }
    ]

    license_test_cases.each do |test_case|
      context "with #{test_case[:title]}" do
        let(:licenses) { test_case[:license_data] }

        it "formats license data correctly" do
          expect(subject[:components].first[:licenses]).to eq(test_case[:expected_licenses])
          validate_cyclonedx
        end
      end
    end
  end

  context 'with components missing version' do
    let(:components) do
      [
        to_hashie_mash(build(:ci_reports_sbom_component), licenses),
        to_hashie_mash(build(:ci_reports_sbom_component, version: nil), licenses)
      ]
    end

    it 'omits version field for components with nil version' do
      expect(subject[:components][0].keys).to include(:version)
      expect(subject[:components][1].keys).not_to include(:version)
      validate_cyclonedx
    end
  end

  context 'with components having empty or nil licenses' do
    let(:components) do
      [
        to_hashie_mash(build(:ci_reports_sbom_component), licenses),
        to_hashie_mash(build(:ci_reports_sbom_component), []),
        to_hashie_mash(build(:ci_reports_sbom_component), nil)
      ]
    end

    it 'omits licenses field for components with empty or nil licenses' do
      expect(subject[:components][0].keys).to include(:licenses)
      expect(subject[:components][1].keys).not_to include(:licenses)
      expect(subject[:components][2].keys).not_to include(:licenses)
      validate_cyclonedx
    end
  end

  describe 'group and name fields' do
    let(:separate) { true }

    context 'when the export does not opt in' do
      let(:separate) { false }
      let(:components) do
        [
          to_hashie_mash(
            build(:ci_reports_sbom_component, name: 'activity-compose',
              namespace: 'androidx.activity', purl_type: 'maven'),
            licenses
          )
        ]
      end

      it 'keeps the combined name and omits group' do
        component = subject[:components].first

        expect(component.keys).not_to include(:group)
        expect(component[:name]).to eq('androidx.activity/activity-compose')
        validate_cyclonedx
      end
    end

    context 'when both namespaced and non-namespaced components are present' do
      let(:components) do
        [
          to_hashie_mash(
            build(:ci_reports_sbom_component, name: 'activity-compose',
              namespace: 'androidx.activity', purl_type: 'maven'),
            licenses
          ),
          to_hashie_mash(
            build(:ci_reports_sbom_component, name: 'curl', purl_type: 'apk'),
            licenses
          )
        ]
      end

      it 'exposes group only for namespaced components' do
        expect(subject[:components].map { |c| c.slice(:group, :name) }).to contain_exactly(
          { group: 'androidx.activity', name: 'activity-compose' },
          { name: 'curl' }
        )
        validate_cyclonedx
      end
    end

    context 'when a namespaced name has no separator' do
      let(:components) do
        [to_hashie_mash(build(:ci_reports_sbom_component, name: 'lodash', purl_type: 'npm'), licenses)]
      end

      it 'omits group and keeps the full name' do
        component = subject[:components].first

        expect(component.keys).not_to include(:group)
        expect(component[:name]).to eq('lodash')
        validate_cyclonedx
      end
    end

    context 'when a namespaced name has multiple separators' do
      let(:components) do
        [
          to_hashie_mash(
            build(:ci_reports_sbom_component, name: 'bar', namespace: 'github.com/foo', purl_type: 'golang'),
            licenses
          )
        ]
      end

      it 'splits on the last separator, keeping the multi-segment group' do
        component = subject[:components].first

        expect(component[:group]).to eq('github.com/foo')
        expect(component[:name]).to eq('bar')
        validate_cyclonedx
      end
    end

    context 'when a namespaced name ends with a separator' do
      let(:components) do
        [Hashie::Mash.new(name: 'abc/', purl_type: 'maven', purl: 'pkg:maven/abc@1.0.0',
          version: '1.0.0', type: 'library', licenses: licenses)]
      end

      it 'does not set group and leaves the name unchanged' do
        component = subject[:components].first

        expect(component.keys).not_to include(:group)
        expect(component[:name]).to eq('abc/')
        validate_cyclonedx
      end
    end
  end

  def to_hashie_mash(component, licenses)
    Hashie::Mash.new(name: component.name, purl: "pkg:#{component.purl_type}/#{component.name}@#{component.version}",
      version: component.version, type: component.component_type, purl_type: component.purl_type,
      licenses: licenses
    )
  end

  def validate_cyclonedx
    report = ::Gitlab::Json.parse(subject.to_json)
    validator = Gitlab::Ci::Parsers::Sbom::Validators::CyclonedxSchemaValidator.new(report)
    expect(validator).to be_valid
  end
end
