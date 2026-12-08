# frozen_string_literal: true

module Gitlab
  module Graphql
    module Subscriptions
      class CapPolicy
        attr_reader :per_scope, :per_user

        def initialize(per_scope:, per_user:)
          unless [per_scope, per_user].all? { |limit| limit.is_a?(Integer) && limit > 0 }
            raise ArgumentError, 'limits must be positive integers'
          end

          @per_scope = per_scope
          @per_user = per_user
        end
      end
    end
  end
end
