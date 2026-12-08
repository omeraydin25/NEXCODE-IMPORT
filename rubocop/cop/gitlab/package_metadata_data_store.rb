# frozen_string_literal: true

module RuboCop
  module Cop
    module Gitlab
      # Inside the PMDB boundary, only `PackageMetadata::DataStore` writes the `pm_*` tables or
      # opens transactions on them, so conflict keys and the database connection live in one place.
      # A stopgap until Packwerk covers the boundary.
      #
      # @example
      #   # bad
      #   PackageMetadata::Advisory.bulk_upsert!(advisories, unique_by: %w[advisory_xid source_xid])
      #   PackageMetadata::Checkpoint.where(data_type: 'licenses').delete_all
      #   PackageMetadata::ApplicationRecord.transaction { ... }
      #   transaction { ... } # in a PMDB model
      #   ApplicationRecord.connection.execute(sql)
      #
      #   # good
      #   pm_transaction { upsert_versions(versions) } # in a `PackageMetadata::DataStore` module
      class PackageMetadataDataStore < RuboCop::Cop::Base
        MSG = 'Write PMDB tables through a `PackageMetadata::DataStore` module. ' \
          'See https://gitlab.com/groups/gitlab-org/-/work_items/24332'

        # @note Leaves out `create`, which the PORO data object factories also define, and the
        #   class-level `update`, `delete` and `destroy`, which read like writes on a loaded record.
        WRITE_METHODS = %i[
          bulk_insert! bulk_upsert! create! create_or_find_by create_or_find_by! delete_all delete_by
          destroy_all destroy_by find_or_create_by find_or_create_by! first_or_create first_or_create!
          insert insert! insert_all insert_all! safe_find_or_create_by safe_find_or_create_by!
          touch_all transaction update_all update_counters upsert upsert_all
        ].to_set.freeze

        CONNECTION_METHODS = %i[
          delete exec_delete exec_insert exec_query exec_update execute insert transaction truncate update
        ].to_set.freeze

        RESTRICT_ON_SEND = (WRITE_METHODS + CONNECTION_METHODS).to_a.freeze

        # @param node [RuboCop::AST::SendNode]
        # @return [void]
        def on_send(node)
          return if data_store?(node.receiver)

          offense = (WRITE_METHODS.include?(node.method_name) && const_rooted?(node.receiver)) ||
            (CONNECTION_METHODS.include?(node.method_name) && connection_call?(node.receiver)) ||
            (node.method?(:transaction) && node.receiver.nil?)

          add_offense(node.loc.selector) if offense

          nil
        end
        alias_method :on_csend, :on_send

        private

        # @param receiver [RuboCop::AST::Node, nil]
        # @return [Boolean, nil] whether the receiver is a constant in a `DataStore` namespace
        def data_store?(receiver)
          receiver&.const_type? && receiver.const_name.split('::').include?('DataStore')
        end

        # @param receiver [RuboCop::AST::Node, nil]
        # @return [Boolean, nil] whether the call chain starts at a constant
        # @note Matches `Model.write` and `Model.where(...).write`, but not a write on a loaded record.
        def const_rooted?(receiver)
          receiver = receiver.receiver while receiver&.call_type?
          receiver&.const_type?
        end

        # @param receiver [RuboCop::AST::Node, nil]
        # @return [Boolean, nil] whether the receiver is a `connection` call
        def connection_call?(receiver)
          receiver&.call_type? && receiver.method?(:connection)
        end
      end
    end
  end
end
