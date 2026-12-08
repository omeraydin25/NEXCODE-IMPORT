# frozen_string_literal: true

FactoryBot.define do
  factory :secrets_manager_variable_migration_run, class: 'SecretsManagement::CiVariablesMigration::Run' do
    namespace { association(:project_namespace) }
    user
  end
end
