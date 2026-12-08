# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::Ingestion::Advisory::AffectedPackageIngestionTask, feature_category: :software_composition_analysis do
  using RSpec::Parameterized::TableSyntax

  describe '.errors_for' do
    let_it_be(:advisory) { create(:pm_advisory) }

    # Running a rule directly ignores conditions like `if:`, so a conditional
    # rule added to the model would wrongly run on every row.
    it 'only runs unconditional validators' do
      expect(described_class.validators.flat_map { |v| v.options.keys } & [:if, :unless, :on]).to be_empty
    end

    # `validate :method` and `before_validation` run under `valid?` but not here.
    it 'adds no validation callbacks besides its validators' do
      model = PackageMetadata::AffectedPackage
      validate_filters = model._validate_callbacks.map(&:filter) - ApplicationRecord._validate_callbacks.map(&:filter)

      expect(validate_filters).to match_array(model.validators)
      expect(model._validation_callbacks.map(&:filter))
        .to match_array(ApplicationRecord._validation_callbacks.map(&:filter))
    end

    it 'skips only the advisory association check' do
      skipped = PackageMetadata::AffectedPackage.validators - described_class.validators

      expect(skipped.flat_map(&:attributes)).to eq([:advisory])
    end

    where(:case_name, :attributes) do
      'valid'                   | {}
      'blank package name'      | { package_name: '' }
      'long package name'       | { package_name: 'a' * 257 }
      'blank affected range'    | { affected_range: '' }
      'long affected range'     | { affected_range: 'a' * 1025 }
      'long solution'           | { solution: 'a' * 2049 }
      'long distro version'     | { distro_version: 'a' * 257 }
      'too many fixed versions' | { fixed_versions: (1..11).map { |i| "1.0.#{i}" } }
      'versions not an array'   | { versions: 'invalid-json' }
      'versions missing commit' | { versions: [{ 'number' => '1.2.3' }] }
      'overrides with bad date' | { overridden_advisory_fields: { 'published_date' => 'not-a-date' } }
      'missing advisory'        | { advisory: nil }
      'several errors at once'  | { advisory: nil, package_name: '', versions: 'invalid-json' }
    end

    with_them do
      it 'returns exactly what the model validations return' do
        record = build(:pm_affected_package, { advisory: advisory }.merge(attributes))

        expect(described_class.errors_for(record)).to eq(record.tap(&:validate).errors.to_hash)
      end
    end
  end

  describe '.execute' do
    let_it_be(:advisory_xid) { 'some-uuid-value' }
    let_it_be(:purl_type) { 'pypi' }
    let_it_be(:package_name) { 'Matching_name' }
    let_it_be(:normalized_name) do
      ::Sbom::PackageUrl::Normalizer.new(type: purl_type, text: package_name).normalize_name
    end

    let!(:existing_advisory) do
      create(:pm_advisory, advisory_xid: advisory_xid)
    end

    let!(:existing_affected_package) do
      create(:pm_affected_package, advisory: existing_advisory, purl_type: purl_type, package_name: normalized_name)
    end

    let(:import_data) do
      [
        build(:pm_advisory_data_object, advisory_xid: advisory_xid,
          affected_packages: [
            build(:pm_affected_package_data_object,
              purl_type: purl_type,
              package_name: package_name,
              fixed_versions: %w[9.9.9],
              versions: [{ 'number' => '1.2.4',
                           'commit' => { 'tags' => ['v1.2.4-tag'], 'sha' => '295cf0778821bf08681e2bd0ef0e6cad04fc3001',
                                         'timestamp' => '20190626162700' } }])
          ]),
        build(:pm_advisory_data_object)
      ]
    end

    let(:advisory_map) { PackageMetadata::Ingestion::Advisory::AdvisoryIngestionTask.execute(import_data) }

    subject(:execute) { described_class.execute(import_data, advisory_map) }

    context 'when affected packages are valid' do
      it 'adds all new affected packages in import data' do
        expect { execute }.to change { PackageMetadata::AffectedPackage.count }.from(1).to(2)
      end

      it 'updates existing affected packages' do
        expect { execute }
          .to change { existing_affected_package.reload.fixed_versions }
          .from(%w[5.2.1.1])
          .to(%w[9.9.9])
          .and change { existing_affected_package.reload.versions }
          .from([{ 'number' => '1.2.3',
                   'commit' => { 'tags' => ['v1.2.3-tag'], 'sha' => '295cf0778821bf08681e2bd0ef0e6cad04fc3001',
                                 'timestamp' => '20190626162700' } }])
          .to([{ 'number' => '1.2.4',
                 'commit' => { 'tags' => ['v1.2.4-tag'], 'sha' => '295cf0778821bf08681e2bd0ef0e6cad04fc3001',
                               'timestamp' => '20190626162700' } }])
      end
    end

    context 'when affected packages are invalid' do
      let(:advisory_with_valid_affected_package) { build(:pm_advisory_data_object) }
      let(:invalid_affected_package) do
        build(:pm_affected_package_data_object, overridden_advisory_fields: 'invalid-json')
      end

      let(:advisory_with_invalid_affected_package) do
        build(:pm_advisory_data_object, affected_packages: [invalid_affected_package])
      end

      let(:import_data) { [advisory_with_valid_affected_package, advisory_with_invalid_affected_package] }

      it 'creates only valid affected packages' do
        expect { execute }.to change { PackageMetadata::AffectedPackage.count }.by(1)
      end

      it 'logs invalid affected packages as an error' do
        expect(Gitlab::ErrorTracking)
          .to receive(:track_exception)
          .with(described_class::Error.new("invalid affected_package"),
            purl_type: invalid_affected_package.purl_type,
            package_name: invalid_affected_package.package_name,
            distro_version: invalid_affected_package.distro_version,
            errors: { overridden_advisory_fields: ['must be a valid json schema'] })
        execute
      end
    end

    context 'when several affected packages in a batch fail different rules' do
      let(:invalid_rows) do
        {
          'blank-range' => [{ affected_range: '' }, { affected_range: ["can't be blank"] }],
          'many-fixes' => [{ fixed_versions: (1..11).map { |i| "1.0.#{i}" } },
            { fixed_versions: ['is too long (maximum is 10 characters)'] }],
          'bad-versions' => [{ versions: 'invalid-json' }, { versions: ['must be a valid json schema'] }]
        }
      end

      let(:import_data) do
        invalid_packages = invalid_rows.map do |name, (attributes, _)|
          build(:pm_affected_package_data_object, package_name: name, **attributes)
        end

        [
          build(:pm_advisory_data_object,
            affected_packages: [build(:pm_affected_package_data_object), *invalid_packages]),
          build(:pm_advisory_data_object)
        ]
      end

      it 'saves the valid rows' do
        expect { execute }.to change { PackageMetadata::AffectedPackage.count }.by(2)
      end

      it 'logs each invalid row with its own errors' do
        invalid_rows.each do |name, (_, errors)|
          expect(Gitlab::ErrorTracking)
            .to receive(:track_exception)
            .with(described_class::Error.new("invalid affected_package"),
              purl_type: 'npm', package_name: name, distro_version: '', errors: errors)
        end

        execute
      end

      it 'does not validate the rows again on save' do
        expect_next_instances_of(PackageMetadata::AffectedPackage, 5) do |record|
          expect(record).not_to receive(:validate!)
        end

        execute
      end
    end

    context 'when overridden advisory fields are valid and present' do
      let(:overrides) { { 'title' => 'Overridden title', 'published_date' => '2024-01-01' } }
      let(:import_data) do
        [build(:pm_advisory_data_object, affected_packages: [
          build(:pm_affected_package_data_object, overridden_advisory_fields: overrides)
        ])]
      end

      it 'persists the overrides' do
        expect { execute }.to change { PackageMetadata::AffectedPackage.count }.by(1)
        expect(PackageMetadata::AffectedPackage.last.overridden_advisory_fields).to eq(overrides)
      end
    end
  end
end
