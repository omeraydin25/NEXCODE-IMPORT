# frozen_string_literal: true

FactoryBot.define do
  factory :secrets_manager_variable_migration_item, class: 'SecretsManagement::CiVariablesMigration::Item' do
    run factory: :secrets_manager_variable_migration_run
    namespace { run.namespace }
    sequence(:variable_id)
    sequence(:variable_key) { |n| "VARIABLE_#{n}" }
    variable_environment_scope { '*' }
    secret_name { variable_key }
    secret_branch { '*' }
  end
end
