# frozen_string_literal: true

module SecretsManagement
  module CiVariablesMigration
    class Run < ApplicationRecord
      self.table_name = 'secrets_manager_variable_migration_runs'

      belongs_to :namespace, optional: false
      belongs_to :user, optional: true
      has_many :items, class_name: 'SecretsManagement::CiVariablesMigration::Item', inverse_of: :run

      enum :state, { running: 0, finished: 1 }
    end
  end
end
