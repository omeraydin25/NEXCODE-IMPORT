# frozen_string_literal: true

module Resolvers
  module Govern
    class ImpactResolver < BaseResolver
      UnmappedReasonError = Class.new(StandardError)

      UNMAPPED_REASON_MESSAGE = 'Could not complete the policy store request'

      authorize_granular_token permissions: :read_govern_policy,
        boundaries: [
          { boundary: :itself, boundary_type: :group },
          { boundary: :instance, boundary_type: :instance }
        ]

      type ::Types::Govern::PolicyImpactType, null: true

      # Rules stay JSON for the experiment stage for the same reason as on the
      # policy mutations: the content is owned by the policy store experiment.
      argument :rules, [GraphQL::Types::JSON],
        required: true,
        validates: { length: { minimum: 1, maximum: ::Types::BaseArgument::MAX_ARRAY_SIZE } },
        description: 'Rules of the policy, at least one. ' \
          "No more than #{::Types::BaseArgument::MAX_ARRAY_SIZE} rules."

      argument :policy_scope, GraphQL::Types::JSON, # rubocop:disable Graphql/JSONType -- free-form experiment content (see comment)
        required: false,
        experiment: { milestone: '19.7' },
        description: 'Authored scope of the policy. Mutually exclusive with scopeRego.'

      argument :scope_rego, GraphQL::Types::String,
        required: false,
        experiment: { milestone: '19.7' },
        description: 'Rego expression scoping the policy. Mutually exclusive with policyScope.'

      # Reasons the caller can act on surface as errors; the gates return null
      # like the policies field does.
      ERROR_REASONS = [:engine_error, :invalid, :unsupported_container].freeze
      NULL_REASONS = [:experiment_not_active, :forbidden].freeze

      def resolve(rules:, policy_scope: nil, scope_rego: nil)
        response = ::Security::SecurityOrchestrationPolicies::PolicyStore::ImpactService
          .new(
            container: object, current_user: current_user,
            params: { rules: rules, policy_scope: policy_scope, scope_rego: scope_rego }
          )
          .execute

        if response.error?
          return if NULL_REASONS.include?(response.reason)

          raise GraphQL::ExecutionError, response.message if ERROR_REASONS.include?(response.reason)

          # Carries the rate_limited error type, so the SLI does not count a refused
          # preview as a server error and clients read the retry delay.
          if response.reason == :rate_limited
            raise ::Gitlab::Graphql::Errors::RateLimitedError.new(
              response.message,
              limit: ::Security::SecurityOrchestrationPolicies::PolicyStore::ImpactService::RATE_LIMIT_KEY
            )
          end

          # Mirror the policies field: track the unmapped reason and surface a generic
          # error rather than collapsing service failures into the same null the gates produce.
          ::Gitlab::ErrorTracking.track_exception(
            UnmappedReasonError.new("Unmapped policy store reason: #{response.reason}"),
            service_message: response.message
          )

          raise GraphQL::ExecutionError, UNMAPPED_REASON_MESSAGE
        end

        response.payload[:impact]
      end
    end
  end
end
