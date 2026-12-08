# frozen_string_literal: true

module Mutations
  module Issuables
    module LockVersionArgument
      extend ActiveSupport::Concern

      included do
        argument :lock_version, GraphQL::Types::Int,
          required: false,
          experiment: { milestone: '19.7' },
          validates: { allow_null: false, numericality: { greater_than_or_equal_to: 0 } },
          description: 'Value of `lockVersion` when the object was last read. If its title or description changed ' \
            'after that, updates that change the title or description fail and return the current object. ' \
            'If omitted, no check is performed.'
      end
    end
  end
end
