# frozen_string_literal: true

module Gitlab
  module PackageMetadata
    module Connector
      class PackageVersionsPds < Pds
        ExpiredUrlError = Class.new(ResponseError)

        DEFAULT_RETRY_AFTER = 5.minutes.to_i
        MAX_RETRY_AFTER = 1.hour.to_i
        SHARD_ID_PATTERN = /\A\h+\z/
        YEAR_NOT_PUBLISHED = 'year_not_published'

        Shard = Data.define(:index, :url)

        # @!attribute [r] listed_shard_count
        #   @return [Integer] the shard entries PDS listed for the year, including those `shards` dropped
        YearSnapshot = Data.define(:year, :snapshot_until, :shards, :listed_shard_count, :complete) do
          # @return [Boolean] whether every shard PDS listed for the year has a usable entry
          def complete?
            complete
          end
        end

        YearsResponse = Data.define(:status, :years, :not_published, :retry_after) do
          # @return [Boolean] whether PDS listed the requested years
          def ok?
            status == :ok
          end
        end

        # @return [Symbol] the Cloud Connector unit primitive the instance token must carry
        def self.unit_primitive
          :package_versions
        end

        # @return [String] the key PDS puts each archive URL under
        def self.archive_url_key
          'signed_url'
        end

        # @param start_year [Integer] first calendar year of the range, inclusive
        # @param end_year [Integer, nil] last calendar year of the range, inclusive; PDS defaults it
        # @return [YearsResponse] status :ok, :year_not_published, :retry_later or :rejected
        # @raise [ResponseError] on any other non-success answer
        def snapshot_years(start_year:, end_year: nil)
          query = { purl_type: registry_id, start_year: start_year, end_year: end_year }.compact
          response = Gitlab::HTTP.get("#{pds_endpoint}/#{FULL_DATASET_PATH}", query: query, headers: request_headers)

          return years_response_from(response) if response.success?
          return retry_later(response) if response.code == 503
          return year_not_published(response) if response.code == 404 && error_reason(response) == YEAR_NOT_PUBLISHED

          if response.code == 400
            log_skipped_purl_type(response)
            return rejected
          end

          log_failure("Failed to fetch #{dataset_label} from PDS", response.code)
          raise ResponseError, "Failed to fetch from PDS: #{response.code}"
        end

        # @param shard [Shard] a listed shard with a URL
        # @param snapshot_until [Integer] the shard's year cutoff
        # @return [Array<Gitlab::PackageMetadata::Connector::NdjsonDataFile>] one data file per NDJSON entry
        # @raise [ExpiredUrlError] when the shard's signed URL has expired
        # @raise [ResponseError] on any other download failure
        def shard_files(shard, snapshot_until:)
          files_from(shard.url, sequence: snapshot_until, chunk: shard.index, snapshot: true)
        end

        private

        # @return [String]
        def dataset_label
          'package versions'
        end

        # @note The base single-snapshot /all doesn't exist for this dataset.
        # @param _checkpoint [PackageMetadata::Checkpoint]
        # @raise [ArgumentError] always
        def full_dataset_files(_checkpoint)
          raise ArgumentError, 'package versions load the full dataset by year: use #snapshot_years'
        end

        # @param signed_url [String]
        # @return [String] the archive bytes
        # @raise [ExpiredUrlError] when the signed URL has expired (403)
        # @raise [ResponseError] on any other failure
        def download(signed_url)
          response = Gitlab::HTTP.get(signed_url, timeout: DOWNLOAD_TIMEOUT)
          return response.body if response.success?

          if response.code == 403
            log(:info, "#{dataset_label.capitalize} signed URL expired", purl_type: sync_config.purl_type, status: 403)
            raise ExpiredUrlError, 'Signed URL expired'
          end

          log_failure("Failed to download #{dataset_label} archive from signed URL", response.code)
          raise ResponseError, "Failed to download archive: #{response.code}"
        end

        # @param response [HTTParty::Response] a 2xx /all answer
        # @return [YearsResponse]
        def years_response_from(response)
          body = parse_json(response.body)
          unless body.is_a?(Hash) && body['years'].is_a?(Array)
            log_unexpected_response(FULL_DATASET_PATH, body)
            return rejected
          end

          log_event("Fetched #{dataset_label} years from PDS", path: FULL_DATASET_PATH, status: response.code)
          years = body['years'].filter_map { |entry| year_snapshot_from(entry) }
          YearsResponse.new(status: :ok, years: years, not_published: Array.wrap(body['not_published']),
            retry_after: nil)
        end

        # @param entry [Object] one element of the /all `years` array
        # @return [YearSnapshot, nil] nil for a malformed entry, which is logged
        def year_snapshot_from(entry)
          return skip_malformed_year(entry) unless valid_year_entry?(entry)

          identified, unidentified = entry['shards'].partition do |shard|
            shard.is_a?(Hash) && shard['shard'].is_a?(String) && shard['shard'].match?(SHARD_ID_PATTERN)
          end
          unidentified.each { |shard| skip_malformed_shard(shard.is_a?(Hash) ? shard : {}) }

          shards = identified
            .map { |shard| Shard.new(index: shard['shard'].to_i(16), url: entry_url(shard).presence) }
            .sort_by(&:index)

          YearSnapshot.new(year: entry['year'], snapshot_until: entry['until'], shards: shards,
            listed_shard_count: entry['shards'].size,
            complete: unidentified.empty? && shards.any? && shards.all?(&:url))
        end

        # @param entry [Object] one element of the /all `years` array
        # @return [Boolean]
        def valid_year_entry?(entry)
          entry.is_a?(Hash) && entry['year'].is_a?(Integer) && entry['until'].is_a?(Integer) &&
            entry['shards'].is_a?(Array)
        end

        # @param entry [Object] a malformed element of the /all `years` array
        # @return [nil]
        def skip_malformed_year(entry)
          log(:error, 'Skipping malformed PDS year entry',
            purl_type: sync_config.purl_type, pds_year: entry.is_a?(Hash) ? entry['year'].to_s.truncate(20) : nil)
          nil
        end

        # @param response [HTTParty::Response] a 503 /all answer
        # @return [YearsResponse]
        def retry_later(response)
          retry_after = Integer(response.headers['retry-after'], 10, exception: false)
          retry_after = retry_after&.positive? ? [retry_after, MAX_RETRY_AFTER].min : DEFAULT_RETRY_AFTER

          log(:info, "PDS can't serve #{dataset_label} yet; retrying later",
            purl_type: sync_config.purl_type, status: response.code,
            pds_reason: error_reason(response)&.to_s&.truncate(100), retry_after: retry_after)
          YearsResponse.new(status: :retry_later, years: [], not_published: [], retry_after: retry_after)
        end

        # @param response [HTTParty::Response] a 404 year_not_published /all answer
        # @return [YearsResponse]
        def year_not_published(response)
          log(:info, "PDS has no published #{dataset_label} year in the requested range",
            purl_type: sync_config.purl_type, status: response.code)
          YearsResponse.new(status: :year_not_published, years: [], not_published: [], retry_after: nil)
        end

        # @return [YearsResponse]
        def rejected
          YearsResponse.new(status: :rejected, years: [], not_published: [], retry_after: nil)
        end

        # @param response [HTTParty::Response]
        # @return [Object, nil] the PDS error reason as sent, or nil when the body isn't a JSON error
        def error_reason(response)
          body = parse_json(response.body)
          body['reason'] if body.is_a?(Hash)
        end

        # @param text [String, nil]
        # @return [Object, nil] the parsed JSON, or nil for an empty or non-JSON body
        def parse_json(text)
          return if text.blank?

          ::Gitlab::Json::SafeParser.parse(text)
        rescue JSON::ParserError
          nil
        end
      end
    end
  end
end
