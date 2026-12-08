# frozen_string_literal: true

module EE
  module Types
    module WorkItems
      module TypeType
        extend ActiveSupport::Concern
        extend ::Gitlab::Utils::Override

        prepended do
          field :enabled_by_default_for_new_namespaces, GraphQL::Types::Boolean,
            null: false,
            description: 'Whether the work item type is enabled by default when new child namespaces are created.',
            method: :enabled_by_default_for_new_namespaces?,
            experiment: { milestone: '19.0' }
        end

        private

        override :current_user_can_create_items?
        def current_user_can_create_items?
          # Test cases need `create_test_case`, which `Issues::BaseService` checks on create.
          return Ability.allowed?(current_user, :create_test_case, context[:resource_parent]) if object.test_case?

          super
        end
      end
    end
  end
end
