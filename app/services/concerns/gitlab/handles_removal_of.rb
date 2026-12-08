# frozen_string_literal: true

# Declares the dependent tables a destroy service removes: `by:` names the service method that
# deletes or nullifies the rows, or `:dependent` for a `dependent:` option on the owner model.
# See doc/development/database/foreign_keys.md#cascading-deletes.
#
# Usage:
#   include Gitlab::HandlesRemovalOf
#   handles_removal_of :widgets, :widget_settings, by: :delete_widgets
#   handles_removal_of :gadgets, by: :dependent
module Gitlab
  module HandlesRemovalOf
    extend ActiveSupport::Concern

    class_methods do
      def handles_removal_of(*tables, by:)
        tables.each { |table| own_removal_handlers[table.to_s] = by }
      end

      # Table name => `by:`, including declarations inherited from superclasses.
      def removal_handlers
        inherited = superclass.respond_to?(:removal_handlers) ? superclass.removal_handlers : {}

        inherited.merge(own_removal_handlers)
      end

      # Declarations made on this class itself, excluding inherited ones.
      def own_removal_handlers
        @own_removal_handlers ||= {}
      end
    end
  end
end
