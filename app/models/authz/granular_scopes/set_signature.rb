# frozen_string_literal: true

module Authz
  module GranularScopes
    # Reduces a set of granular scopes to a value that is equal for two sets exactly when they
    # grant the same access, whatever the order of the scopes or of their permissions. An OAuth
    # application's declared set and the copy a consent grant holds are compared this way.
    class SetSignature
      # @param scopes [Enumerable<Authz::GranularScope>]
      # @return [Array<Array>] sorted [access, namespace_id, permissions] tuples
      def self.for(scopes)
        scopes
          .map { |scope| [scope.access.to_s, scope.namespace_id, Array(scope.permissions).map(&:to_s).sort] }
          .sort_by { |access, namespace_id, permissions| [access, namespace_id.to_i, permissions] }
      end
    end
  end
end
