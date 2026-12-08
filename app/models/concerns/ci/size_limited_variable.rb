# frozen_string_literal: true

module Ci
  # Caps the byte size of a variable value against the shared
  # `ci_variable_value_size` and `ci_variable_file_value_size` plan limits.
  # Includers define `size_limit_owner`, `size_limit_enforced?` and `limits_doc_link`.
  module SizeLimitedVariable
    extend ActiveSupport::Concern
    include Gitlab::Utils::StrongMemoize
    include Gitlab::Loggable

    included do
      # value_changed? compares the decrypted value, so resubmitting an unchanged
      # value is not an edit.
      validate :value_within_size_limit, if: -> { value_changed? || variable_type_changed? }
    end

    class_methods do
      def limits_doc_link
        raise Gitlab::AbstractMethodError, "#{self} must define .limits_doc_link"
      end
    end

    private

    def size_limit_owner
      raise Gitlab::AbstractMethodError, "#{self.class} must define #size_limit_owner"
    end

    def size_limit_enforced?
      raise Gitlab::AbstractMethodError, "#{self.class} must define #size_limit_enforced?"
    end

    def value_within_size_limit
      # An invalid key is echoed back in the message below, so skip it until it is known safe.
      return if errors[:key].any?
      return if size_limit == 0 || value_size <= size_limit

      limit = override_size_limit
      over_limit = value_size > limit
      rejected = over_limit && size_limit_enforced?
      log_size_limit_exceeded(limit, over_limit: over_limit, rejected: rejected)
      return unless rejected

      errors.add(:base, format(
        _('Value for variable %{key} exceeds the %{limit} limit. For more information, see %{link}'),
        key: key,
        limit: ActiveSupport::NumberHelper.number_to_human_size(limit),
        link: self.class.limits_doc_link
      ))
    end

    def override_size_limit
      return size_limit unless file? && size_limit < Ci::PipelineVariableItem::OVERRIDE_FILE_VALUE_SIZE
      return size_limit unless ::Feature.enabled?(:ci_pipeline_variable_limits_override, size_limit_actor, type: :ops)

      Ci::PipelineVariableItem::OVERRIDE_FILE_VALUE_SIZE
    end

    def log_size_limit_exceeded(limit, over_limit:, rejected:)
      entry = build_structured_payload_labkit(
        Labkit::Fields::LOG_MESSAGE => 'CI variable value exceeds the plan size limit',
        Labkit::Fields::GL_ROOT_NAMESPACE_ID => size_limit_actor.id,
        extra: {
          owner_type: size_limit_owner.class.name,
          owner_id: size_limit_owner.id,
          variable_type: variable_type,
          value_size: value_size,
          plan_limit: size_limit,
          limit: limit,
          override: limit > size_limit,
          over_limit: over_limit,
          rejected: rejected
        }
      )
      # The API validates a rejected variable again after the save, which would log it twice.
      strong_memoize_with(:size_limit_log, entry) { Gitlab::AppJsonLogger.info(entry) }
    end

    def size_limit_actor
      size_limit_owner.root_ancestor
    end
    strong_memoize_attr :size_limit_actor

    def value_size
      value.to_s.bytesize
    end

    def size_limit
      return 0 unless plan_limits

      file? ? plan_limits.ci_variable_file_value_size : plan_limits.ci_variable_value_size
    end

    def plan_limits
      size_limit_owner&.actual_limits
    end
    strong_memoize_attr :plan_limits
  end
end
