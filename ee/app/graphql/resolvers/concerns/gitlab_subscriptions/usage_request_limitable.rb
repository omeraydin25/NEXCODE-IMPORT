# frozen_string_literal: true

module GitlabSubscriptions
  module UsageRequestLimitable
    extend ActiveSupport::Concern

    MAX_FIELDS_PER_REQUEST = 12
    REQUEST_COUNT_KEY = :subscription_usage_request_field_count
    REQUEST_LIMIT_ERROR = 'This request has too many subscription usage fields. ' \
      "Request at most #{MAX_FIELDS_PER_REQUEST} subscriptionUsage, trialUsage, or creditsUsage fields " \
      'in one request.'.freeze

    private

    def check_usage_request_limit!(namespace)
      return unless usage_request_limit_available?

      field_count = increment_usage_request_count
      return if field_count <= MAX_FIELDS_PER_REQUEST

      enforce = ::Feature.enabled?(:enforce_subscription_usage_request_limits, namespace, type: :gitlab_com_derisk)

      log_usage_request_limit(namespace, field_count, enforce)

      return unless enforce

      raise ::Gitlab::Graphql::Errors::LimitError, REQUEST_LIMIT_ERROR
    end

    def usage_request_limit_available?
      ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)
    end

    def increment_usage_request_count
      ::Gitlab::SafeRequestStore[REQUEST_COUNT_KEY] = ::Gitlab::SafeRequestStore[REQUEST_COUNT_KEY].to_i + 1
    end

    def log_usage_request_limit(namespace, field_count, enforce)
      ::Gitlab::AppJsonLogger.info(
        ::Labkit::Fields::CLASS_NAME => self.class.name,
        ::Labkit::Fields::GL_USER_ID => current_user.id,
        ::Labkit::Fields::GL_ROOT_NAMESPACE_ID => namespace&.id,
        ::Labkit::Fields::LOG_MESSAGE => 'Subscription usage request limit exceeded',
        ::Labkit::Fields::ADDITIONAL_DETAILS => "field_count: #{field_count}, throttled: #{enforce}"
      )
    end
  end
end
