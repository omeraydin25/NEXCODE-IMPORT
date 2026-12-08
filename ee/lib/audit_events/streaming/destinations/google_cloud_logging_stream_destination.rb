# frozen_string_literal: true

module AuditEvents
  module Streaming
    module Destinations
      class GoogleCloudLoggingStreamDestination < BaseStreamDestination
        TIMESTAMP_WINDOW = 1.day
        PARTIAL_ERRORS_TYPE = 'type.googleapis.com/google.logging.v2.WriteLogEntriesPartialErrors'

        def stream
          gcp_logger = AuditEvents::GoogleCloud::LoggingService::Logger.new
          response = gcp_logger.log(
            @destination.config["clientEmail"],
            @destination.secret_token,
            track_body_size(json_payload)
          )

          ensure_success(response)
        end

        # Non-breaking: the Cloud Logging API accepts multiple `entries`, so a
        # batch maps to a multi-entry write.
        def stream_batch(event_bodies)
          gcp_logger = AuditEvents::GoogleCloud::LoggingService::Logger.new
          response = gcp_logger.log(
            destination.config["clientEmail"],
            destination.secret_token,
            track_body_size(batch_json_payload(event_bodies))
          )

          ensure_success(response)
        end

        protected

        # @note Google's error message is left out because it can quote the rejected entry. The status,
        #   failed entry count and largest entry size are enough to tell an oversized entry apart.
        # @param response [HTTParty::Response] a non-2xx response
        # @return [Hash] log fields
        def rejection_details(response)
          error = google_error(response)

          {
            gcp_error_status: error['status'],
            gcp_failed_entry_count: failed_entry_count(error),
            max_entry_bytes: @log_entries&.map { |entry| entry.to_json.bytesize }&.max
          }.compact
        end

        # @note With partialSuccess, Google writes the valid entries and lists each rejected one
        #   in the 400 response. A write where every entry was rejected stored nothing, so it fails.
        # @param response [HTTParty::Response] a non-2xx response
        # @return [Boolean]
        def partially_written?(response)
          failed = failed_entry_count(google_error(response)).to_i
          failed > 0 && failed < @log_entries.to_a.size
        end

        private

        # @note A proxy in front of Google can answer with a non-JSON body.
        # @param response [HTTParty::Response] a non-2xx response
        # @return [Hash] the response's `error` object, or an empty hash
        def google_error(response)
          parsed = Gitlab::Json::SafeParser.parse(response.body.to_s)
          error = parsed['error'] if parsed.is_a?(Hash)
          error.is_a?(Hash) ? error : {}
        rescue JSON::ParserError
          {}
        end

        # @param error [Hash] the response's `error` object
        # @return [Integer, nil] how many entries a partialSuccess write rejected (logEntryErrors, keyed by index)
        def failed_entry_count(error)
          partial_errors = Array(error['details']).find do |detail|
            detail.is_a?(Hash) && detail['@type'] == PARTIAL_ERRORS_TYPE
          end

          partial_errors&.dig('logEntryErrors')&.size
        end

        # Signet::AuthorizationError carries the response for a rejected token request,
        # and has none after googleauth's retries run out on a 5xx or network error.
        # make_creds raises RSAError for a malformed PEM.
        def classify_error(error)
          case error
          when Signet::AuthorizationError then error.response ? :auth : :connection
          when OpenSSL::PKey::RSAError then :invalid_config
          else super
          end
        end

        def json_payload
          @log_entries = [log_entry]
          { 'entries' => @log_entries }.to_json
        end

        # @note partialSuccess: without it, Google rejects the whole write when one entry is invalid,
        #   for example over the 256 KiB entry limit.
        # @param event_bodies [Array<Hash>] serialized event bodies
        # @return [String] the entries:write request body
        def batch_json_payload(event_bodies)
          @log_entries = event_bodies.map { |body| log_entry_for(body) }
          { 'entries' => @log_entries, 'partialSuccess' => true }.to_json
        end

        def log_entry
          log_entry_for(parse_request_body)
        end

        # @note Cloud Logging drops a duplicate from query results only when both
        #   insertId and timestamp match, so both come from the event, not the delivery.
        # @param json_payload [Hash] the serialized event body
        # @return [Hash] the Cloud Logging log entry
        def log_entry_for(json_payload)
          {
            'logName' => full_log_path,
            'resource' => {
              'type' => 'global'
            },
            'severity' => 'INFO',
            'insertId' => json_payload['id'].presence&.to_s,
            'timestamp' => entry_timestamp(json_payload['created_at']),
            'jsonPayload' => json_payload
          }.compact
        end

        # @note Cloud Logging silently drops an entry older than the log bucket's retention
        #   (1 day at the shortest) and rejects one more than 1 day ahead.
        # @param created_at [String, nil] the event's created_at, in ISO 8601
        # @return [String, nil] created_at, or nil so the entry keeps the receive time and is not deduplicated
        def entry_timestamp(created_at)
          return if created_at.blank?

          created_at if Time.iso8601(created_at.to_s).between?(TIMESTAMP_WINDOW.ago, TIMESTAMP_WINDOW.from_now)
        rescue ArgumentError
          nil
        end

        def parse_request_body
          ::Gitlab::Json.safe_parse(request_body)
        rescue JSON::ParserError => e
          Gitlab::ErrorTracking.log_exception(e)
          # For audit events, we prefer to send the data even if it exceeds safe_parse limits
          # rather than lose critical compliance information
          ::Gitlab::Json.parse(request_body)
        end

        def full_log_path
          "projects/#{@destination.config['googleProjectIdName']}/logs/#{@destination.config['logIdName']}"
        end
      end
    end
  end
end
