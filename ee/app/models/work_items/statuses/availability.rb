# frozen_string_literal: true

module WorkItems
  module Statuses
    # Single source of truth for whether status is available for a work item
    # type in a namespace, so every layer that must honor it (widget exposure,
    # lifecycle resolution, the type projection, and the validation layer) asks
    # the same question.
    #
    # Status is scoped to the root ancestor, so availability is always evaluated
    # on the root namespace.
    module Availability
      # Types with status whose type-lifecycle connection isn't guaranteed in custom-lifecycle namespaces. The provider
      # masks a missing connection until `ensure_connection!` persists it. New types with status go here. The only way
      # to remove a type is a backfill of its type-lifecycle rows for every root namespace with custom lifecycles.
      LIFECYCLE_MASKED_BASE_TYPES = %w[epic test_case ticket].freeze

      def self.lifecycle_masked_base_types
        LIFECYCLE_MASKED_BASE_TYPES
      end

      # @note Flag names stay literal per type for the Gitlab/FeatureFlagKeyDynamic cop. Without a root namespace,
      #   a flagged type is disabled because the root-scoped flag can't be evaluated.
      def self.status_enabled_for_base_type?(base_type, root_namespace)
        case base_type.to_s
        when 'epic'
          return false unless root_namespace

          ::Feature.enabled?(:work_item_status_for_epics, root_namespace)
        when 'test_case'
          return false unless root_namespace

          ::Feature.enabled?(:work_item_test_case_migration, root_namespace)
        when 'ticket'
          return false unless root_namespace

          ::Feature.enabled?(:work_item_ticket_migration, root_namespace)
        else
          true
        end
      end

      # @note Licensed namespaces follow the per-type flag. Unlicensed ones need the rows flag; masked types stay off.
      def self.write_status_row?(base_type, root_namespace)
        return false unless root_namespace

        if root_namespace.licensed_feature_available?(:work_item_status)
          status_enabled_for_base_type?(base_type, root_namespace)
        else
          write_rows_without_license?(base_type, root_namespace)
        end
      end

      # @note Masked types keep the license gate because their validation layer depends on widget visibility.
      def self.write_rows_without_license?(base_type, root_namespace)
        return false unless root_namespace
        return false if lifecycle_masked_base_types.include?(base_type.to_s)

        ::Feature.enabled?(:work_item_status_rows_without_license, root_namespace, type: :gitlab_com_derisk)
      end
    end
  end
end
