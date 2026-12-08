# frozen_string_literal: true

module Import
  module Sync
    module Repositories
      module WorkItems
        # What one page of listed GitHub issues needs for its changed pull requests: their details, then their
        # reviews in batches. The details are all read first. A pull request is versioned by its details' update
        # time, and a review submitted after they were read raises it, so the pull request is read again next pass.
        # Reading the reviews first would let such a review go missing for good.
        class PullRequestPage
          def initialize(provider_issues, reconciler:, client:, repository:, reviews_fetcher:, renew_lease:)
            @reviews_fetcher = reviews_fetcher
            @unchanged = provider_issues.select { |issue| issue[:pull_request] }
              .to_h { |issue| [issue[:number], reconciler.listed_version_applied?(issue)] }

            changed = @unchanged.reject { |_number, unchanged| unchanged }.keys
            @details = changed.index_with do |number|
              renew_lease.call
              client.pull_request(repository.provider_full_name, number)
            end
            @batch_for = batches_of(changed)
            @fetched_reviews = {}
          end

          def unchanged?(number)
            @unchanged.fetch(number)
          end

          def details(number)
            @details.fetch(number)
          end

          # @note Reads the batch the pull request is in on first use, so a page whose pull requests are all
          #   skipped reads no review.
          def reviews(number)
            @fetched_reviews.merge!(@reviews_fetcher.fetch(@batch_for.fetch(number))) unless
              @fetched_reviews.key?(number)

            @fetched_reviews.delete(number)
          end

          private

          def batches_of(numbers)
            batch_size = ::Gitlab::GithubImport::Clients::PullRequestReviews::MAX_PULL_REQUESTS_PER_QUERY

            numbers.each_slice(batch_size).each_with_object({}) do |batch, batch_for|
              batch.each { |number| batch_for[number] = batch }
            end
          end
        end
      end
    end
  end
end
