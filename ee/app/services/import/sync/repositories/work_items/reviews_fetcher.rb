# frozen_string_literal: true

module Import
  module Sync
    module Repositories
      module WorkItems
        # Fetches the reviews of several pull requests at once with one GraphQL request. A pull request GraphQL
        # cannot fully answer for is read over REST. A schema error marks GraphQL unavailable for the host for a
        # while, so a pass does not keep paying for a query that is known to fail. Rate limits propagate for the
        # caller's backoff; timeouts and oversized queries are retried once with smaller batches.
        class ReviewsFetcher
          GRAPHQL_UNAVAILABLE_CACHE_TIMEOUT = 6.hours
          SCHEMA_ERROR_CODES = %w[undefinedField undefinedType argumentNotAccepted argumentLiteralsIncompatible
            selectionMismatch missingRequiredArguments].freeze
          RATE_LIMITED_ERROR_CODE = 'RATE_LIMITED'
          TOO_BIG_ERROR_CODES = %w[RESOURCE_LIMITS_EXCEEDED MAX_NODE_LIMIT_EXCEEDED].freeze
          TIMEOUT_MESSAGE = /time(d)?[ -]?out|something went wrong/i
          SMALLER_BATCH_EXCEPTIONS = [::Octokit::ServerError, ::Faraday::TimeoutError].freeze

          def self.graphql_unavailable_cache_key(host)
            "github-import/pull-request-reviews-graphql-unavailable/#{host}"
          end

          def self.graphql_unavailable?(host)
            ::Gitlab::Cache::Import::Caching.read(graphql_unavailable_cache_key(host), refresh: false).present?
          end

          def self.mark_graphql_unavailable!(host)
            ::Gitlab::Cache::Import::Caching.write(
              graphql_unavailable_cache_key(host), true, timeout: GRAPHQL_UNAVAILABLE_CACHE_TIMEOUT
            )
          end

          def initialize(repository, client:, renew_lease: -> {})
            @repository = repository
            @client = client
            @renew_lease = renew_lease
          end

          # @param pull_request_numbers [Array<Integer>] no larger than the client's GraphQL batch limit
          # @return [Hash] pull request number => Array of review Hashes shaped like the GitHub REST
          #   reviews response (compatible with Representation::PullRequestReview)
          def fetch(pull_request_numbers)
            return fetch_via_rest(pull_request_numbers) if self.class.graphql_unavailable?(host)

            fetch_via_graphql(pull_request_numbers)
          end

          private

          attr_reader :repository, :client, :renew_lease

          def fetch_via_graphql(pull_request_numbers, split: true)
            renew_lease.call
            response = request_reviews(pull_request_numbers)
            return in_smaller_batches(pull_request_numbers, split) if response.nil?

            raise_rate_limit_error(response) if error_codes(response).include?(RATE_LIMITED_ERROR_CODE)
            return in_smaller_batches(pull_request_numbers, split) if too_big?(response)
            return fetch_after_failure(response, pull_request_numbers) if response[:data].blank?

            reviews_by_pull_request(response, pull_request_numbers)
          end

          # @note Only the GraphQL request is rescued, so a failing REST read is not retried through GraphQL.
          def request_reviews(pull_request_numbers)
            client.pull_request_reviews_graphql(repository.provider_full_name, pull_request_numbers)
          rescue *SMALLER_BATCH_EXCEPTIONS
            nil
          end

          # @note One retry with halves bounds the requests during an outage; what still fails is read over REST.
          def in_smaller_batches(pull_request_numbers, split)
            if split && pull_request_numbers.size > 1
              pull_request_numbers.each_slice((pull_request_numbers.size / 2.0).ceil)
                .map { |half| fetch_via_graphql(half, split: false) }
                .reduce(:merge)
            else
              fetch_via_rest(pull_request_numbers, reason: 'GraphQL batch failed')
            end
          end

          def fetch_after_failure(response, pull_request_numbers)
            error = ::Import::Sync::Errors::PullRequestReviewsGraphqlError.new(graphql_error_message(response))
            # A response without data is a schema error only if it says so; anything else may be specific to
            # this repository or request, and must not switch GraphQL off for the whole host.
            self.class.mark_graphql_unavailable!(host) if schema_error?(response)

            ::Gitlab::ErrorTracking.track_exception(
              error, provider_host: host, import_sync_repository_id: repository.id
            )
            fetch_via_rest(pull_request_numbers, reason: 'GraphQL pull request reviews unavailable', error: error)
          end

          def fetch_via_rest(pull_request_numbers, reason: nil, error: nil)
            log_rest_fallback(pull_request_numbers, reason, error) if reason && pull_request_numbers.any?

            pull_request_numbers.index_with do |number|
              renew_lease.call
              client.pull_request_reviews(repository.provider_full_name, number).to_a
            end
          end

          def log_rest_fallback(pull_request_numbers, reason, error)
            payload = {
              message: "#{reason}, reading reviews over REST",
              provider_host: host,
              import_sync_repository_id: repository.id,
              pull_request_numbers: pull_request_numbers
            }

            if error
              ::Gitlab::GithubImport::Logger.warn(payload.merge(::Labkit::Fields::ERROR_MESSAGE => error.message))
            else
              ::Gitlab::GithubImport::Logger.info(payload)
            end
          end

          def error_codes(response)
            Array(response[:errors]).map { |error| error[:type] || error.dig(:extensions, :code) }
          end

          def too_big?(response)
            return true if (error_codes(response) & TOO_BIG_ERROR_CODES).any?

            response[:data].blank? && graphql_error_message(response).match?(TIMEOUT_MESSAGE)
          end

          def schema_error?(response)
            (error_codes(response) & SCHEMA_ERROR_CODES).any?
          end

          def raise_rate_limit_error(response)
            raise ::Gitlab::GithubImport::RateLimitError, graphql_error_message(response)
          end

          def graphql_error_message(response)
            Array(response[:errors]).filter_map { |error| error[:message] }.join(', ')
          end

          # @note A pull request GraphQL cannot fully answer for (not found, more reviews than one page, or a
          #   review it cannot identify) is read over REST, since no reviews would version it as applied.
          def reviews_by_pull_request(response, pull_request_numbers)
            repository_data = response.dig(:data, :repository) || {}
            reviews = pull_request_numbers.index_with do |number|
              reviews_from(repository_data[:"pr_#{number}"])
            end
            unanswered = reviews.select { |_number, found| found.nil? }.keys

            reviews = reviews.compact.merge(fetch_via_rest(unanswered, reason: 'GraphQL gave no complete answer'))
            pull_request_numbers.index_with { |number| reviews.fetch(number) }
          end

          def reviews_from(pull_request_data)
            reviews = pull_request_data&.dig(:reviews)
            nodes = reviews&.dig(:nodes)
            return if nodes.nil? || reviews.dig(:pageInfo, :hasNextPage) || nodes.any?(&:nil?)

            converted = nodes.map { |node| review_from_graphql_node(node) }
            converted unless converted.any?(&:nil?)
          end

          # @note A review that cannot be identified or versioned makes the whole pull request be read over REST.
          def review_from_graphql_node(node)
            id = Integer(node[:fullDatabaseId], exception: false)
            author = node[:author]
            submitted_at = time_from_graphql(node[:submittedAt])
            updated_at = time_from_graphql(node[:updatedAt])

            return unless id&.positive? && updated_at
            return if node[:submittedAt].present? && submitted_at.nil?
            return if author && author[:databaseId].nil?

            {
              id: id,
              state: node[:state],
              body: node[:body],
              submitted_at: submitted_at,
              updated_at: updated_at,
              user: author && { id: author[:databaseId], login: author_login(author) }
            }
          end

          # @note GraphQL names a bot by its slug (dependabot), REST adds a suffix (dependabot[bot]). The suffix
          #   keeps its source user the same whichever path read it first, and stops a lookup of the slug, which
          #   can be another GitHub account.
          def author_login(author)
            author[:__typename] == 'Bot' ? "#{author[:login]}[bot]" : author[:login]
          end

          # @note Octokit parses REST timestamps into times, so both paths hand the same type on. A value that
          #   does not parse gives nil, whether Time.zone.parse returns nil for it or raises.
          def time_from_graphql(value)
            Time.zone.parse(value) if value.present?
          rescue ArgumentError
            nil
          end

          def host
            URI.parse(client.api_endpoint).host
          end
        end
      end
    end
  end
end
