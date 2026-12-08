# frozen_string_literal: true

module Sbom
  # Returns one page of linked vulnerability ids for each occurrence in a batch,
  # in a single query with one LATERAL index scan per occurrence.
  class DependencyVulnerabilitiesFinder
    def initialize(occurrence_ids, limit:, offset: 0, reverse: false)
      @occurrence_ids = occurrence_ids
      @limit = limit
      @offset = offset
      @reverse = reverse
    end

    # rubocop:disable CodeReuse/ActiveRecord -- a LATERAL query specific to this finder
    def execute
      return ::Sbom::OccurrencesVulnerability.none if occurrence_ids.blank?

      page = Arel::Table.new(:page)
      occurrences = ::Sbom::Occurrence.arel_table

      ::Sbom::OccurrencesVulnerability
        .select(page[:sbom_occurrence_id], page[:vulnerability_id])
        .from([occurrences, page_query.arel.lateral.as(page.name)])
        .where(occurrences[:id].in(occurrence_ids))
    end

    private

    attr_reader :occurrence_ids, :limit, :offset, :reverse

    def page_query
      table = ::Sbom::OccurrencesVulnerability.arel_table

      relation = ::Sbom::OccurrencesVulnerability
        .select(:sbom_occurrence_id, :vulnerability_id)
        .where(table[:sbom_occurrence_id].eq(::Sbom::Occurrence.arel_table[:id]))
        .order(vulnerability_id: reverse ? :desc : :asc)
        .limit(limit)

      offset > 0 ? relation.offset(offset) : relation
    end
    # rubocop:enable CodeReuse/ActiveRecord
  end
end
