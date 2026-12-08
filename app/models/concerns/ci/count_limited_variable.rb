# frozen_string_literal: true

module Ci
  # Caps the number of variables an owner holds against the `count_limit_name` plan limit.
  # Includers set `count_limit_name` and `count_limit_scope`, and define `count_limit_owner`,
  # `count_limit_enforced?` and `limits_doc_link`.
  module CountLimitedVariable
    extend ActiveSupport::Concern
    include Gitlab::Utils::StrongMemoize
    include Gitlab::Loggable

    included do
      class_attribute :count_limit_name
      class_attribute :count_limit_scope

      validate :variable_count_within_limit, on: :create
    end

    class_methods do
      def limits_doc_link
        raise Gitlab::AbstractMethodError, "#{self} must define .limits_doc_link"
      end
    end

    private

    def count_limit_owner
      raise Gitlab::AbstractMethodError, "#{self.class} must define #count_limit_owner"
    end

    def count_limit_enforced?
      raise Gitlab::AbstractMethodError, "#{self.class} must define #count_limit_enforced?"
    end

    def variable_count_within_limit
      limits = count_limit_owner&.actual_limits
      return unless limits&.exceeded?(count_limit_name, count_limit_relation)

      limit = limits.limit_for(count_limit_name)
      override = count_limit_overridden?
      rejected = !override && count_limit_enforced?
      log_count_limit_exceeded(limit, override: override, rejected: rejected)
      return unless rejected

      errors.add(:base, format(
        _('The number of CI/CD variables exceeds the limit of %{limit}. For more information, see %{link}'),
        limit: limit,
        link: self.class.limits_doc_link
      ))
    end

    def count_limit_overridden?
      ::Feature.enabled?(:ci_variable_count_limit_override, count_limit_actor, type: :ops)
    end

    def log_count_limit_exceeded(limit, override:, rejected:)
      entry = build_structured_payload_labkit(
        Labkit::Fields::LOG_MESSAGE => 'CI variable count exceeds the plan limit',
        Labkit::Fields::GL_ROOT_NAMESPACE_ID => count_limit_actor.id,
        extra: {
          owner_type: count_limit_owner.class.name,
          owner_id: count_limit_owner.id,
          count: count_limit_relation.count,
          limit: limit,
          override: override,
          over_limit: true,
          rejected: rejected
        }
      )
      # The API validates a rejected variable again after the save, which would log it twice.
      strong_memoize_with(:count_limit_log, entry) { Gitlab::AppJsonLogger.info(entry) }
    end

    def count_limit_relation
      self.class.where(count_limit_scope => count_limit_owner)
    end

    def count_limit_actor
      count_limit_owner.root_ancestor
    end
    strong_memoize_attr :count_limit_actor
  end
end
