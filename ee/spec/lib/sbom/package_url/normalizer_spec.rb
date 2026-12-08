# frozen_string_literal: true

require 'fast_spec_helper'
require 'rspec-parameterized'

require_relative '../../../support/shared_contexts/lib/sbom/package_url_shared_contexts'

RSpec.describe Sbom::PackageUrl::Normalizer, feature_category: :dependency_management do
  shared_examples 'name normalization' do
    context 'with bitbucket url' do
      let(:type) { 'bitbucket' }
      let(:text) { 'Purl_Spec' }

      it 'downcases text' do
        is_expected.to eq('purl_spec')
      end
    end

    context 'with github url' do
      let(:type) { 'github' }
      let(:text) { 'Purl_Spec' }

      it 'downcases text' do
        is_expected.to eq('purl_spec')
      end
    end

    context 'with golang url' do
      let(:type) { 'golang' }
      let(:text) { 'github.com/Docker/docker' }

      it 'downcases text' do
        is_expected.to eq('github.com/docker/docker')
      end
    end

    context 'with pypi url' do
      let(:type) { 'pypi' }

      %w[Purl_Spec Purl.Spec Purl-Spec Purl--Spec].each do |input_text|
        context "and based on #{described_class::PYPI_REGEX}" do
          let(:text) { input_text }

          it { is_expected.to eq 'purl-spec' }
        end
      end

      %w[purl-spec purlspec].each do |input_text|
        context "and not based on #{described_class::PYPI_REGEX}" do
          let(:text) { input_text }

          it { is_expected.to eq input_text }
        end
      end
    end

    context 'with other urls' do
      let(:type) { 'npm' }
      let(:text) { 'Purl_Spec' }

      it 'does not change the text' do
        is_expected.to eq(text)
      end
    end
  end

  describe 'normalized types' do
    subject(:normalize_name) { described_class.new(type: type, text: 'Mixed_Case.Name').normalize_name }

    it 'lists every normalized type once' do
      expect(described_class::NORMALIZED_TYPES)
        .to match_array(described_class::DOWNCASED_TYPES + described_class::PEP503_TYPES)
    end

    described_class::DOWNCASED_TYPES.each do |downcased_type|
      context "with the downcased type #{downcased_type}" do
        let(:type) { downcased_type }

        it { is_expected.to eq('mixed_case.name') }
      end
    end

    described_class::PEP503_TYPES.each do |pep503_type|
      context "with the PEP 503 type #{pep503_type}" do
        let(:type) { pep503_type }

        it { is_expected.to eq('mixed-case-name') }
      end
    end

    context 'with a type that is not normalized' do
      let(:type) { 'npm' }

      it 'is not listed and keeps the text' do
        expect(described_class::NORMALIZED_TYPES).not_to include(type)
        expect(normalize_name).to eq('Mixed_Case.Name')
      end
    end
  end

  describe '#normalize_name' do
    subject(:normalize_name) { described_class.new(type: type, text: text).normalize_name }

    it_behaves_like 'name normalization'

    context 'when text is nil' do
      let(:type) { 'npm' }
      let(:text) { nil }

      it 'raises an error' do
        expect { normalize_name }.to raise_error(ArgumentError, 'Name is required')
      end
    end
  end

  describe '#normalize_namespace' do
    subject(:normalize_namespace) { described_class.new(type: type, text: text).normalize_namespace }

    it_behaves_like 'name normalization'

    context 'when text is nil' do
      let(:type) { 'npm' }
      let(:text) { nil }

      it 'allows nil values' do
        expect(normalize_namespace).to be_nil
      end
    end
  end

  describe '.normalize_name' do
    it 'normalizes as the instance method does' do
      expect(described_class.normalize_name(type: 'pypi', text: 'Evil_Pkg.Name')).to eq('evil-pkg-name')
    end

    it 'accepts a symbol type' do
      expect(described_class.normalize_name(type: :golang, text: 'GitHub.com/Evil')).to eq('github.com/evil')
    end

    context 'with invalid names' do
      [nil, 123, { 'oops' => true }, []].each do |value|
        it "returns #{value.inspect} untouched rather than raising" do
          expect(described_class.normalize_name(type: 'golang', text: value)).to eq(value)
        end
      end
    end
  end
end
