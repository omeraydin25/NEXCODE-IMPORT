# frozen_string_literal: true

module Types
  module SecretsManagement
    # rubocop:disable Graphql/AuthorizeTypes -- Reached only through CiVariablesSecretsMigrationType, which its resolver authorizes
    class CiVariablePotentialSecretReasonType < BaseObject
      graphql_name 'CiVariablePotentialSecretReason'
      description 'Reason a CI/CD variable looks like a secret.'

      authorize_granular_token parent_authorizes: :read_variable

      field :kind, Types::SecretsManagement::CiVariablePotentialSecretReasonKindEnum,
        null: false,
        description: 'Kind of the reason.'

      field :rule_id, GraphQL::Types::String,
        null: true,
        description: 'ID of the Secret Detection rule that matched the variable. ' \
          'Null unless the kind is `SECRET_DETECTION_RULE`.'

      field :title, GraphQL::Types::String,
        null: true,
        description: 'Title of the Secret Detection rule that matched the variable. ' \
          'Null unless the kind is `SECRET_DETECTION_RULE`.'
    end
    # rubocop:enable Graphql/AuthorizeTypes
  end
end
