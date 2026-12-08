# frozen_string_literal: true

module ApprovalRules
  class BaseService < BaseContainerService
    MISSING_METHOD_ERROR = Class.new(StandardError)

    def execute
      return access_denied unless skip_authorization || authorized?

      action
    end

    private

    def action
      raise MISSING_METHOD_ERROR, "Please define an `action` method in #{self.class.name}"
    end

    attr_accessor :rule

    def authorized?
      raise MISSING_METHOD_ERROR, "Please define an `authorized?` method in #{self.class.name}"
    end

    def skip_authorization
      @skip_authorization ||= params&.delete(:skip_authorization)
    end

    def success
      trigger_merge_request_update_subscriptions if rule.is_a?(ApprovalMergeRequestRule)

      ServiceResponse.success(payload: { rule: rule })
    end

    def error
      ServiceResponse.error(message: rule.errors.messages, payload: { rule: rule })
    end

    def trigger_merge_request_update_subscriptions
      merge_request = rule.merge_request
      merge_request.reset_approval_cache!
      GraphqlTriggers.merge_request_approval_state_updated(merge_request)
      GraphqlTriggers.merge_request_merge_status_updated(merge_request)
    end

    def merge_request_activity_counter
      Gitlab::UsageDataCounters::MergeRequestActivityUniqueCounter
    end

    def access_denied
      ServiceResponse.error(message: %w[Prohibited], reason: :access_denied)
    end
  end
end
