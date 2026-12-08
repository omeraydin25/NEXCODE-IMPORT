# frozen_string_literal: true

module SecretsManagement
  module CiVariablesMigration
    class Item < ApplicationRecord
      self.table_name = 'secrets_manager_variable_migration_items'

      belongs_to :run, class_name: 'SecretsManagement::CiVariablesMigration::Run', optional: false,
        inverse_of: :items
      belongs_to :namespace, optional: false

      populate_sharding_key :namespace_id, source: :run

      enum :state, { waiting: 0, creating: 1, created: 2, failed: 3 }, scopes: false
      enum :variable_type, Enums::Ci::Variable::TYPES, scopes: false

      enum :failure_reason, {
        secret_operation_in_progress: 0,
        openbao_unavailable: 1,
        create_failed: 2,
        secret_exists: 3,
        variable_changed: 4,
        access_lost: 5,
        entitlement_blocked: 6,
        project_inactive: 7,
        secrets_manager_inactive: 8,
        interrupted: 9
      }, scopes: false

      validates :variable_id, :variable_key, :variable_environment_scope, :secret_name, :secret_branch,
        presence: true
      validates :variable_key, :secret_name, length: { maximum: 255 }
      validates :variable_environment_scope, :secret_branch, length: { maximum: 512 }
    end
  end
end
