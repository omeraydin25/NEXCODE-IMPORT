# frozen_string_literal: true

module Govern
  # Entry point to the policy-platform gRPC service
  # (https://gitlab.com/gitlab-org/primitives/policy-platform), which stores
  # and compiles Policy Store policies.
  module PolicyPlatform
    Error = Class.new(StandardError)
    # Its message can carry service internals, so it is for logs, not for users.
    EngineError = Class.new(Error)

    class ValidationError < Error
      attr_reader :field_violations

      def initialize(message = nil, field_violations: [])
        super(message)
        @field_violations = field_violations
      end
    end
  end
end
