# frozen_string_literal: true

module Types
  module PermissionTypes
    module Ci
      class Runner < BasePermissionType
        graphql_name 'RunnerPermissions'

        authorize_granular_token parent_authorizes: :read_runner

        abilities :read_runner, :update_runner, :delete_runner, :assign_runner
      end
    end
  end
end
