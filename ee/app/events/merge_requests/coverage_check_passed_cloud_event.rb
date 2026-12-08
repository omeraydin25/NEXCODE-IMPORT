# frozen_string_literal: true

module MergeRequests
  # Published when a head pipeline's coverage clears the merge request's Coverage-Check approval rule.
  # The pipeline completion triggers it, so the event has no user.
  class CoverageCheckPassedCloudEvent < BaseCloudEvent
    event_type :coverage_check_passed

    class << self
      def build(merge_request:)
        build_for_merge_request(merge_request: merge_request, current_user: nil)
      end
    end
  end
end
