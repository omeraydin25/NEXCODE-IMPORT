# frozen_string_literal: true

module Types
  module Ci
    class NamespaceSettingsType < BaseObject
      graphql_name 'CiCdSettings'

      authorize :read_ci_namespace_settings
      authorize_granular_token permissions: :read_ci_namespace_settings, boundary: :namespace, boundary_type: :group

      field :pipeline_variables_default_role, GraphQL::Types::String,
        null: true,
        description: 'Indicates the default minimum role required to override pipeline variables in the namespace.'
    end
  end
end
