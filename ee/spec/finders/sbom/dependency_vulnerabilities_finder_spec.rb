# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sbom::DependencyVulnerabilitiesFinder, feature_category: :dependency_management do
  let_it_be(:project) { create(:project) }
  let_it_be(:occurrence) { create(:sbom_occurrence, project: project) }
  let_it_be(:other_occurrence) { create(:sbom_occurrence, project: project) }
  let_it_be(:occurrence_without_vulnerabilities) { create(:sbom_occurrence, project: project) }

  let_it_be(:vulnerability_ids) { link_vulnerabilities(occurrence, 4) }
  let_it_be(:other_vulnerability_ids) { link_vulnerabilities(other_occurrence, 2) }

  let(:occurrence_ids) { [occurrence.id, other_occurrence.id, occurrence_without_vulnerabilities.id] }
  let(:args) { { limit: 3 } }

  subject(:rows) { described_class.new(occurrence_ids, **args).execute }

  def link_vulnerabilities(occurrence, count)
    create_list(:vulnerability, count, project: occurrence.project).map do |vulnerability|
      create(:sbom_occurrences_vulnerability, occurrence: occurrence, vulnerability: vulnerability,
        project: occurrence.project)
      vulnerability.id
    end.sort
  end

  def vulnerability_ids_for(occurrence)
    rows.select { |row| row.sbom_occurrence_id == occurrence.id }.map(&:vulnerability_id).sort
  end

  it 'returns at most limit rows for each occurrence, starting from the lowest vulnerability id', :aggregate_failures do
    expect(vulnerability_ids_for(occurrence)).to eq(vulnerability_ids.first(3))
    expect(vulnerability_ids_for(other_occurrence)).to eq(other_vulnerability_ids)
    expect(vulnerability_ids_for(occurrence_without_vulnerabilities)).to be_empty
  end

  it 'loads all occurrences in one query' do
    expect { rows.to_a }.to match_query_count(1)
  end

  context 'with an offset' do
    let(:args) { { limit: 2, offset: 1 } }

    it 'skips the same number of rows on every occurrence', :aggregate_failures do
      expect(vulnerability_ids_for(occurrence)).to eq(vulnerability_ids[1..2])
      expect(vulnerability_ids_for(other_occurrence)).to eq(other_vulnerability_ids.drop(1))
    end
  end

  context 'when reversed' do
    let(:args) { { limit: 2, reverse: true } }

    it 'returns rows starting from the highest vulnerability id', :aggregate_failures do
      expect(vulnerability_ids_for(occurrence)).to eq(vulnerability_ids.last(2))
      expect(vulnerability_ids_for(other_occurrence)).to eq(other_vulnerability_ids)
    end
  end

  context 'without occurrence ids' do
    let(:occurrence_ids) { [] }

    it 'returns no rows without querying', :aggregate_failures do
      expect { rows.to_a }.not_to exceed_query_limit(0)
      expect(rows).to be_empty
    end
  end
end
