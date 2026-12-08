# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::DataObjects::CveEnrichment, feature_category: :software_composition_analysis do
  describe '.create' do
    let(:data) do
      {
        "cve_id" => "CVE-2023-12345",
        "epss_score" => 0.5,
        "is_known_exploit" => false
      }
    end

    subject(:create) { described_class.create(data, nil) }

    it { is_expected.to be_kind_of(described_class) }

    it 'sets cve_id, epss_score and is_known_exploit from the data' do
      is_expected.to match(have_attributes(
        cve_id: "CVE-2023-12345",
        epss_score: 0.5,
        is_known_exploit: false
      ))
    end

    context 'when the record carries a field this version does not know' do
      subject(:create!) { described_class.create(data.merge('unknown_field' => 'x'), nil) }

      it 'ignores it and still builds the object' do
        expect(create!).to have_attributes(cve_id: 'CVE-2023-12345')
      end
    end

    context 'when an attribute is missing' do
      using RSpec::Parameterized::TableSyntax

      subject(:create!) { described_class.create(data.except(attribute.to_s), nil) }

      where(:attribute) do
        [[:cve_id], [:epss_score]]
      end

      with_them do
        specify { expect { create! }.to raise_error(ArgumentError) }
      end
    end
  end

  describe '==' do
    let(:obj) { described_class.new(cve_id: "CVE-2023-12345", epss_score: 0.85, is_known_exploit: false) }

    subject(:equality) { obj == other }

    context 'when all attributes are equal' do
      let(:other) { obj }

      it { is_expected.to be(true) }
    end

    context 'when cve_id does not match' do
      let(:other) { obj.dup.tap { |o| o.cve_id = "CVE-2023-54321" } }

      it { is_expected.to be(false) }
    end

    context 'when epss_score does not match' do
      let(:other) { obj.dup.tap { |o| o.epss_score = 0.9 } }

      it { is_expected.to be(false) }
    end

    context 'when is_known_exploit does not match' do
      let(:other) { obj.dup.tap { |o| o.is_known_exploit = true } }

      it { is_expected.to be(false) }
    end
  end
end
