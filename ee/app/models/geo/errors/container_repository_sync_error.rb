# frozen_string_literal: true

module Geo
  module Errors
    # Raised by ContainerRepositorySync#execute once every tag has been
    # attempted, when any of them failed to sync. A failed removal is only
    # logged. It is raised after the sync loop rather than inside the per-tag
    # rescue, which was tried and reverted in
    # https://gitlab.com/gitlab-org/gitlab/-/merge_requests/195515.
    class ContainerRepositorySyncError < BaseError
      MAX_REPORTED_TAGS = 5
      MAX_REPORTED_TAG_LENGTH = 24

      # @param failures [Array<Hash>] each failure is { tag:, error_class: }
      # @param attempted [Integer] the number of tags attempted
      def initialize(failures, attempted)
        @failures = failures
        @attempted = attempted

        super(error_message) # so #message and #to_s agree
      end

      # @note Merged into the Sentry event's extra payload by
      #   Gitlab::ErrorTracking::ContextPayloadGenerator#extra_payload, so the
      #   per-tag error classes reach triage and not only geo.log.
      def sentry_extra_data
        {
          failed_tag_count: @failures.size,
          attempted: @attempted,
          failed_error_classes: @failures.map { |failure| failure.fetch(:error_class) }.tally
        }
      end

      private

      def error_message
        "#{@failures.size} of #{@attempted} #{'tag'.pluralize(@attempted)} failed to sync: " \
          "#{abbreviated_tag_list}"
      end

      def abbreviated_tag_list
        names = @failures.map { |failure| failure[:tag].to_s.truncate(MAX_REPORTED_TAG_LENGTH) }
        shown = names.first(MAX_REPORTED_TAGS)
        remainder = names.size - shown.size

        remainder > 0 ? "#{shown.join(', ')}, and #{remainder} more" : shown.join(', ')
      end
    end
  end
end
