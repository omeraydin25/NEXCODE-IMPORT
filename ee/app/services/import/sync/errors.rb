# frozen_string_literal: true

module Import
  module Sync
    module Errors
      ProviderIdentityError = Class.new(StandardError)
      StaleApplicationError = Class.new(StandardError)
      InactiveAuthorityError = Class.new(StandardError)
      PlaceholderReferenceLoadError = Class.new(StandardError)
      MappingConflictError = Class.new(StandardError)
      ProviderObjectError = Class.new(StandardError)
      MissingCredentialsError = Class.new(StandardError)
      UserDeauthorizedError = Class.new(MissingCredentialsError)
      LfsReconciliationError = Class.new(StandardError)
      PullRequestReviewsGraphqlError = Class.new(StandardError)
      # Recorded for a GitHub object that sync skipped, instead of the original error, whose message can carry the
      # rejected content.
      RejectedObjectError = Class.new(StandardError)
    end
  end
end
