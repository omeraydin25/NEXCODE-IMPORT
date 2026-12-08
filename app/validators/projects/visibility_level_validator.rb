# frozen_string_literal: true

module Projects
  class VisibilityLevelValidator < ActiveModel::Validator
    def validate(record)
      return unless validate_visibility_level?(record)

      validate_by_namespace(record)
      validate_as_fork(record)
    end

    private

    def validate_visibility_level?(record)
      record.new_record? || record.changes.has_key?(:visibility_level)
    end

    def validate_by_namespace(record)
      return if record.visibility_level_allowed_by_namespace?

      level_name = Gitlab::VisibilityLevel.level_name(record.visibility_level).downcase
      # Use group visibility level directly when available to avoid stale association issues
      namespace_visibility = record.group ? record.group.visibility_level : record.namespace.visibility_level
      namespace_level_name = Gitlab::VisibilityLevel.level_name(namespace_visibility).downcase
      record.errors.add(
        :visibility_level,
        format(
          _("%{level_name} is not allowed in a %{namespace_level_name} namespace."),
          level_name: level_name, namespace_level_name: namespace_level_name
        )
      )
    end

    def validate_as_fork(record)
      return if record.visibility_level_allowed_as_fork?

      level_name = Gitlab::VisibilityLevel.level_name(record.visibility_level).downcase
      record.errors.add(
        :visibility_level,
        format(
          _("%{level_name} is not allowed since the fork source project has lower visibility."),
          level_name: level_name
        )
      )
    end
  end
end
