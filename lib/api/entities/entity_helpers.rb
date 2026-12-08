# frozen_string_literal: true

module API
  module Entities
    module EntityHelpers
      def can_read(attr, &block)
        ->(obj, opts) { Ability.allowed?(opts[:user], :"read_#{attr}", yield(obj)) }
      end

      def can_delete(attr, &block)
        ->(obj, opts) { Ability.allowed?(opts[:user], :"delete_#{attr}", yield(obj)) }
      end

      def expose_restricted(attr, documentation: {}, &block)
        expose attr, documentation: documentation, if: can_read(attr, &block)
      end
    end
  end
end
