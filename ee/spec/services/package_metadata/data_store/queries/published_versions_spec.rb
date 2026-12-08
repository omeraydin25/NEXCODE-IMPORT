# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::DataStore::Queries::PublishedVersions, feature_category: :software_composition_analysis do
  describe '.published_versions' do
    let_it_be(:lodash_4) { create(:pm_published_version, purl_type: :npm, name: 'lodash', version: '4.17.21') }
    let_it_be(:lodash_3) { create(:pm_published_version, purl_type: :npm, name: 'lodash', version: '3.10.1') }
    let_it_be(:react) { create(:pm_published_version, purl_type: :npm, name: 'react', version: '18.3.1') }
    let_it_be(:pypi_lodash) { create(:pm_published_version, purl_type: :pypi, name: 'lodash', version: '4.17.21') }

    it 'returns the versions matching each name and version pair in the purl type' do
      result = described_class.published_versions(:npm, [%w[lodash 4.17.21], %w[react 18.3.1]])

      expect(result).to contain_exactly(lodash_4, react)
    end

    it 'matches name and version together, not each on its own' do
      result = described_class.published_versions(:npm, [%w[lodash 18.3.1], %w[react 4.17.21]])

      expect(result).to be_empty
    end

    it 'leaves out pairs that have no row' do
      result = described_class.published_versions(:npm, [%w[lodash 3.10.1], %w[left-pad 1.3.0]])

      expect(result).to contain_exactly(lodash_3)
    end

    it 'reads only the requested purl type' do
      result = described_class.published_versions(:pypi, [%w[lodash 4.17.21]])

      expect(result).to contain_exactly(pypi_lodash)
    end

    it 'returns each version once when a pair repeats' do
      result = described_class.published_versions(:npm, [%w[react 18.3.1], %w[react 18.3.1]])

      expect(result.to_a).to eq([react])
    end

    it 'quotes names and versions' do
      quoted = create(:pm_published_version, purl_type: :npm, name: "o'reilly", version: "1.0'")

      expect(described_class.published_versions(:npm, [["o'reilly", "1.0'"]])).to contain_exactly(quoted)
    end

    it 'returns nothing for an empty batch' do
      expect(described_class.published_versions(:npm, [])).to be_empty
    end

    it 'raises for an unknown purl type, even with an empty batch', :aggregate_failures do
      expect { described_class.published_versions(:not_a_purl_type, [%w[lodash 4.17.21]]) }.to raise_error(KeyError)
      expect { described_class.published_versions(:not_a_purl_type, []) }.to raise_error(KeyError)
    end
  end
end
