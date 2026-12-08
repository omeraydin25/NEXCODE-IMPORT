# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::AffectedPackageDataObject, feature_category: :software_composition_analysis do
  describe '.create' do
    let(:purl_type) { 'npm' }
    let(:hash) do
      {
        "name" => "org.jenkins-ci.plugins/google-kubernetes-engine",
        "affected_range" => "(,0.7.0]",
        "solution" => "Upgrade to version 0.8 or above.",
        "fixed_versions" => ["0.8"],
        "distro" => "1.1",
        "versions" => [{ 'number' => '1.2.3',
                         'commit' => { 'tags' => ['v1.2.3-tag'], 'sha' => '295cf0778821bf08681e2bd0ef0e6cad04fc3001',
                                       'timestamp' => '20190626162700' } }]
      }
    end

    subject(:create) { described_class.create(hash, purl_type) }

    it { is_expected.to be_kind_of(described_class) }

    it 'maps the hash fields to the data object attributes' do
      is_expected.to match(have_attributes(purl_type: 'npm',
        package_name: 'org.jenkins-ci.plugins/google-kubernetes-engine', affected_range: '(,0.7.0]',
        solution: 'Upgrade to version 0.8 or above.', fixed_versions: ["0.8"], distro_version: "1.1",
        "versions" => [{ 'number' => '1.2.3',
                         'commit' => { 'tags' => ['v1.2.3-tag'], 'sha' => '295cf0778821bf08681e2bd0ef0e6cad04fc3001',
                                       'timestamp' => '20190626162700' } }]))
    end

    context 'when the package carries a field this version does not know' do
      subject(:create!) { described_class.create(hash.merge('unknown_field' => 'x'), purl_type) }

      it 'ignores it and still builds the object' do
        expect(create!).to have_attributes(package_name: 'org.jenkins-ci.plugins/google-kubernetes-engine')
      end
    end

    context 'when an attribute is missing' do
      using RSpec::Parameterized::TableSyntax

      subject(:create!) { described_class.create(hash.except(attribute.to_s), purl_type) }

      context 'when the attribute is required' do
        where(:attribute) do
          [[:name], [:affected_range]]
        end

        with_them do
          specify { expect { create! }.to raise_error(ArgumentError) }
        end
      end

      context 'when the attribute is optional' do
        where(:attribute) do
          [[:distro_version], [:solution], [:fixed_versions], [:versions]]
        end

        with_them do
          specify { expect { create! }.not_to raise_error }
        end
      end
    end
  end
end
