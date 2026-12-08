# frozen_string_literal: true

module Namespaces
  module Groups
    class VisibilityLevelValidator < ActiveModel::Validator
      def validate(record)
        validate_by_projects(record)
        validate_by_sub_groups(record)
        validate_by_organization(record) if validate_visibility_level?(record)
        validate_by_parent(record)
      end

      private

      def validate_visibility_level?(record)
        record.new_record? || record.changes.has_key?(:visibility_level)
      end

      def validate_by_organization(record)
        return if record.visibility_level_allowed_by_organization?

        record.errors.add(
          :visibility_level,
          "#{record.visibility} is not allowed since the organization has a " \
            "#{record.organization.visibility} visibility."
        )
      end

      def validate_by_parent(record)
        return if record.visibility_level_allowed_by_parent?

        record.errors.add(
          :visibility_level,
          "#{record.visibility} is not allowed since the parent group has a #{record.parent.visibility} visibility."
        )
      end

      def validate_by_projects(record)
        return if record.visibility_level_allowed_by_projects?

        record.errors.add(
          :visibility_level,
          "#{record.visibility} is not allowed since this group contains projects with higher visibility."
        )
      end

      def validate_by_sub_groups(record)
        return if record.visibility_level_allowed_by_sub_groups?

        record.errors.add(
          :visibility_level,
          "#{record.visibility} is not allowed since there are sub-groups with higher visibility."
        )
      end
    end
  end
end
