# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SecretsManagement::CiVariablesMigration::Item, feature_category: :secrets_management do
  subject(:item) { build(:secrets_manager_variable_migration_item) }

  describe 'associations' do
    it { is_expected.to belong_to(:run).class_name('SecretsManagement::CiVariablesMigration::Run').required }
    it { is_expected.to belong_to(:namespace).required }
  end

  describe 'enums' do
    it 'defines the item states' do
      is_expected.to define_enum_for(:state)
        .with_values(waiting: 0, creating: 1, created: 2, failed: 3)
        .without_scopes
    end

    it 'defines the failure reasons' do
      is_expected.to define_enum_for(:failure_reason).with_values(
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
      ).without_scopes
    end

    it 'defines the variable types of CI/CD variables' do
      is_expected.to define_enum_for(:variable_type).with_values(env_var: 1, file: 2).without_scopes
    end
  end

  describe 'sharding key' do
    let_it_be(:run) { create(:secrets_manager_variable_migration_run) }

    subject { build(:secrets_manager_variable_migration_item, run: run, namespace_id: nil) }

    it { is_expected.to populate_sharding_key(:namespace_id).with(run.namespace_id) }
  end

  describe 'validations' do
    it { is_expected.to validate_presence_of(:variable_id) }
    it { is_expected.to validate_presence_of(:variable_key) }
    it { is_expected.to validate_presence_of(:variable_environment_scope) }
    it { is_expected.to validate_presence_of(:secret_name) }
    it { is_expected.to validate_presence_of(:secret_branch) }
    it { is_expected.to validate_length_of(:variable_key).is_at_most(255) }
    it { is_expected.to validate_length_of(:variable_environment_scope).is_at_most(512) }
    it { is_expected.to validate_length_of(:secret_name).is_at_most(255) }
    it { is_expected.to validate_length_of(:secret_branch).is_at_most(512) }
  end
end
