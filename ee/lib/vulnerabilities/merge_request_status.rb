# frozen_string_literal: true

module Vulnerabilities
  # Builds the `<source>:<status>` entries indexed as `merge_request_statuses` in Elasticsearch.
  # Filters must build their values here: Elasticsearch matches nothing for a misspelled keyword.
  module MergeRequestStatus
    CREATED = 'created'
    MERGED = 'merged'
    STATUSES = [CREATED, MERGED].freeze

    # Bounds what one indexing batch loads: a preload batch of vulnerabilities with the maximum number of links each.
    MAX_LINKS_PER_BATCH = ::Search::Elastic::Reference::PRELOAD_BATCH_SIZE *
      MergeRequestLink::MAX_MERGE_REQUEST_LINKS_PER_VULNERABILITY
    MERGE_REQUEST_BATCH_SIZE = 1_000

    # Raises ArgumentError for an unknown source or status so a typo cannot reach the index or a filter.
    # The link's enum keys are indexed as strings, so a renamed key needs a reindex.
    #
    # @param source [String] a key of `MergeRequestLink.sources`
    # @param status [String] one of `STATUSES`
    # @return [String] the `<source>:<status>` entry
    # @raise [ArgumentError] for an unknown source or status
    def self.entry(source, status)
      raise ArgumentError, "Unknown merge request link source: #{source}" unless MergeRequestLink.sources.key?(source)
      raise ArgumentError, "Unknown merge request status: #{status}" unless STATUSES.include?(status)

      "#{source}:#{status}"
    end

    # Takes merge request links and returns `{ vulnerability_id => ["ai_workflow:merged", "unknown:created"] }`,
    # keeping the highest status per source.
    #
    # @param links [Enumerable<Vulnerabilities::MergeRequestLink>]
    # @param merged_merge_request_ids [Set<Integer>]
    # @return [Hash{Integer => Array<String>}] sorted entries keyed by vulnerability ID
    def self.entries_by_vulnerability_id(links, merged_merge_request_ids)
      statuses_by_vulnerability_id = links.each_with_object({}) do |link, result|
        source = indexed_source(link)
        # A source added by a newer version reads as nil here. Skipping it keeps indexing going in mixed deployments.
        next unless source

        statuses = result[link.vulnerability_id] ||= {}

        if merged_merge_request_ids.include?(link.merge_request_id)
          statuses[source] = MERGED
        else
          statuses[source] ||= CREATED
        end
      end

      statuses_by_vulnerability_id.transform_values do |statuses|
        statuses.map { |source, status| entry(source, status) }.sort
      end
    end

    # TODO: Remove the created_by_ai_workflow fallback once the source copy migration has run everywhere.
    # https://gitlab.com/gitlab-org/gitlab/-/work_items/638640
    def self.indexed_source(link)
      link.source == 'unknown' && link.created_by_ai_workflow ? 'ai_workflow' : link.source
    end
    private_class_method :indexed_source
  end
end
