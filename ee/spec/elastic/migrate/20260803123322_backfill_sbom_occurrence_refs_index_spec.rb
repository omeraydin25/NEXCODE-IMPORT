# frozen_string_literal: true

require 'spec_helper'
require File.expand_path('ee/elastic/migrate/20260803123322_backfill_sbom_occurrence_refs_index.rb')

RSpec.describe BackfillSbomOccurrenceRefsIndex, feature_category: :dependency_management do
  it_behaves_like 'a deprecated Advanced Search migration', 20260803123322

  describe 'skipping' do
    let(:version) { 20260803123322 }

    it 'is skipped, so a halted run does not block later migrations', :aggregate_failures do
      expect(Elastic::DataMigrationService[version].skip?).to be(true)
      expect(Elastic::DataMigrationService.migrations(exclude_skipped: true).map(&:version)).not_to include(version)
    end
  end
end
