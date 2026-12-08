# frozen_string_literal: true

module Types
  module Ci
    class ApplicationSettingType < BaseObject
      graphql_name 'CiApplicationSettings'

      authorize :read_application_setting
      authorize_granular_token permissions: :read_application_setting, boundary: :instance, boundary_type: :instance,
        assignable_when: [:admin]

      field :keep_latest_artifact, GraphQL::Types::Boolean, null: true,
        description: 'Whether to keep the latest jobs artifacts.'
    end
  end
end
