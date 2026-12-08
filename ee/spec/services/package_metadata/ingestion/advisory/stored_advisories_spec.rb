# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::Ingestion::Advisory::StoredAdvisories, feature_category: :software_composition_analysis do
  describe 'FIELDS' do
    it 'includes every advisory field change detection compares' do
      compared_fields = PackageMetadata::Ingestion::Advisory::ChangeDetectionTask::ADVISORY_FIELDS

      expect(described_class::FIELDS).to include(*compared_fields)
    end
  end

  describe '#[]' do
    subject(:stored_advisories) { described_class.new(import_data) }

    let_it_be(:stored) { create(:pm_advisory, source_xid: 'trivy-db') }

    let(:stored_data_object) do
      build(:pm_advisory_data_object, advisory_xid: stored.advisory_xid, source_xid: 'trivy-db')
    end

    let(:new_data_object) { build(:pm_advisory_data_object) }
    let(:import_data) { [stored_data_object, new_data_object] }

    it 'returns the stored advisory with the fields change detection reads' do
      advisory = stored_advisories[described_class.key(stored_data_object)]

      expect(advisory).to eq(stored)
      expect(advisory.attributes.keys).to match_array(described_class::FIELDS.map(&:to_s))
    end

    it 'returns nil for a new advisory' do
      expect(stored_advisories[described_class.key(new_data_object)]).to be_nil
    end

    context 'when the same advisory comes from a source it is not stored for' do
      let(:other_source_data_object) do
        build(:pm_advisory_data_object, advisory_xid: stored.advisory_xid, source_xid: 'glad')
      end

      let(:import_data) { [stored_data_object, other_source_data_object] }

      it 'returns the stored advisory only for its own source' do
        expect(stored_advisories[described_class.key(stored_data_object)]).to eq(stored)
        expect(stored_advisories[described_class.key(other_source_data_object)]).to be_nil
      end
    end

    it 'reads the stored advisories in one query when built, before any lookup' do
      expect { stored_advisories }.not_to exceed_query_limit(1)

      expect do
        stored_advisories[described_class.key(stored_data_object)]
        stored_advisories[described_class.key(new_data_object)]
      end.not_to exceed_query_limit(0)
    end

    it 'keeps the values stored when built, even if they change afterwards' do
      stored_advisories

      PackageMetadata::Advisory.find(stored.id).update!(published_date: stored.published_date + 1.day)

      expect(stored_advisories[described_class.key(stored_data_object)].published_date).to eq(stored.published_date)
    end

    context 'when there is no import data' do
      let(:import_data) { [] }

      it 'does not query' do
        expect { stored_advisories }.not_to exceed_query_limit(0)
      end
    end
  end
end
