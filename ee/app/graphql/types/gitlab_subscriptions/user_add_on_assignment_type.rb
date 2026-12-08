# frozen_string_literal: true

module Types
  module GitlabSubscriptions
    class UserAddOnAssignmentType < Types::BaseObject
      graphql_name 'UserAddOnAssignment'
      description 'An assignment of an AddOnPurchase to a User.'

      authorize :read_add_on_purchase

      authorize_granular_token permissions: :read_add_on_purchase,
        boundaries: [
          { boundary: :namespace, boundary_type: :group },
          { boundary: :instance, boundary_type: :instance, assignable_when: [:admin] }
        ]

      field :add_on_purchase,
        type: ::Types::GitlabSubscriptions::AddOnPurchaseType,
        null: false,
        description: 'Add-on purchase the user is assigned to.'
    end
  end
end
