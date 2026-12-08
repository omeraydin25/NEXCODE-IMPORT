# frozen_string_literal: true

module Types
  module Ci
    module Minutes
      # this type only exposes data related to the current user
      class NamespaceMonthlyUsageType < BaseObject
        graphql_name 'CiMinutesNamespaceMonthlyUsage'

        include ::Gitlab::Graphql::Authorize::AuthorizeResource

        authorize :read_usage

        PROJECTS_RATE_LIMIT_KEYS = %i[
          ci_minutes_usage_projects_per_minute
          ci_minutes_usage_projects_per_hour
        ].freeze

        field :month, ::GraphQL::Types::String, null: true,
          description: 'Month related to the usage data.'

        field :month_iso8601,
          ::GraphQL::Types::ISO8601Date,
          method: :date,
          null: true,
          description: 'Month related to the usage data in ISO 8601 date format.'

        field :minutes,
          ::GraphQL::Types::Int,
          null: true,
          method: :amount_used,
          description: 'Total number of compute minutes used by all projects in the namespace.'

        field :projects,
          ::Types::Ci::Minutes::ProjectMonthlyUsageType.connection_type,
          null: true,
          description: 'Compute usage data for projects in the namespace.',
          deprecated: {
            reason: 'Use `ciMinutesProjectMonthlyUsage`',
            milestone: '19.1'
          }

        field :shared_runners_duration,
          ::GraphQL::Types::Int,
          null: true,
          description: 'Total duration (in seconds) of shared runners use by the namespace for the month.'

        def month
          object.date.strftime('%B')
        end

        def projects
          if projects_throttled?
            raise_resource_not_available_error!(::Gitlab::ApplicationRateLimiter.throttled_error_message)
          end

          ::Ci::Minutes::ProjectMonthlyUsage.for_namespace_monthly_usage(object)
        end

        private

        def projects_throttled?
          return false unless projects_rate_limit_available?

          ::Gitlab::SafeRequestStore.fetch([:ci_minutes_usage_projects_throttled, object.namespace.id]) do
            exceeded_keys = PROJECTS_RATE_LIMIT_KEYS.select do |key|
              ::Gitlab::ApplicationRateLimiter.throttled?(key, scope: { user: current_user })
            end

            next false if exceeded_keys.empty?

            enforce = projects_rate_limit_enforced?
            log_projects_rate_limit(exceeded_keys, enforce)
            enforce
          end
        end

        def projects_rate_limit_available?
          ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)
        end

        def projects_rate_limit_enforced?
          ::Feature.enabled?(:enforce_ci_minutes_usage_rate_limits, object.namespace, type: :gitlab_com_derisk)
        end

        def log_projects_rate_limit(exceeded_keys, enforce)
          ::Gitlab::AppJsonLogger.info(
            ::Labkit::Fields::CLASS_NAME => self.class.name,
            ::Labkit::Fields::GL_USER_ID => current_user.id,
            ::Labkit::Fields::GL_ROOT_NAMESPACE_ID => object.namespace.id,
            ::Labkit::Fields::LOG_MESSAGE => 'Compute usage projects rate limit exceeded',
            ::Labkit::Fields::ADDITIONAL_DETAILS =>
              "exceeded_rate_limits: '#{exceeded_keys.join(',')}', throttled: #{enforce}"
          )
        end
      end
    end
  end
end
