# frozen_string_literal: true

module Gitlab
  module GithubImport
    module Clients
      module PullRequestReviews
        # Keeps a batch near the size measured for the proposal (about 50 aliases per query, 1 point).
        MAX_PULL_REQUESTS_PER_QUERY = 50

        REVIEWS_PER_PULL_REQUEST = 100

        # @note Fetches reviews for several pull requests in one request, one aliased `pullRequest` field each.
        def pull_request_reviews_graphql(repo_name, pull_request_numbers)
          if pull_request_numbers.size > MAX_PULL_REQUESTS_PER_QUERY
            raise ArgumentError, "pull_request_numbers must not exceed #{MAX_PULL_REQUESTS_PER_QUERY} per query"
          end

          owner, name = repo_name.split('/', 2)
          query = pull_request_reviews_query(pull_request_numbers)

          with_rate_limit { graphql_post(query, { owner: owner, name: name }) }
        end

        private

        def pull_request_reviews_query(pull_request_numbers)
          aliased_fields = pull_request_numbers.map { |number| pull_request_alias(Integer(number)) }.join(' ')

          "query($owner: String!, $name: String!) { repository(owner: $owner, name: $name) { #{aliased_fields} } }"
        end

        def pull_request_alias(number)
          "pr_#{number}: pullRequest(number: #{number}) { #{reviews_fields} }"
        end

        def reviews_fields
          <<~GRAPHQL.squish
            reviews(first: #{REVIEWS_PER_PULL_REQUEST}) {
              pageInfo {
                hasNextPage
              }
              nodes {
                fullDatabaseId
                state
                body
                submittedAt
                updatedAt
                author {
                  __typename
                  login
                  ... on Bot {
                    databaseId
                  }
                  ... on Mannequin {
                    databaseId
                  }
                  ... on Organization {
                    databaseId
                  }
                  ... on User {
                    databaseId
                  }
                }
              }
            }
          GRAPHQL
        end
      end
    end
  end
end
