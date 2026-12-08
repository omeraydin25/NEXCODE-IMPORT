# frozen_string_literal: true

module Ai
  module DuoWorkflows
    # Why a workflow endpoint refused a request, for callers that branch on it. The API sends it
    # as `reason` in the body and in HEADER, for callers that stream the response and do not read
    # the body, such as ServerSideExecutionService. Workhorse passes a refused pre-authorization
    # back unchanged, headers included.
    module RefusalReason
      HEADER = 'X-Gitlab-Duo-Workflow-Refusal'

      # The group's IP restriction refused the request's address.
      IP_RESTRICTED = 'ip_restricted'

      module_function

      # @param headers [Hash, HTTParty::Response::Headers] the response headers
      # @return [Boolean]
      def ip_restricted?(headers)
        headers[HEADER] == IP_RESTRICTED
      end
    end
  end
end
