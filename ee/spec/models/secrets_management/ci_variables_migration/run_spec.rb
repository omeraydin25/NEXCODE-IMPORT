# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SecretsManagement::CiVariablesMigration::Run, feature_category: :secrets_management do
  subject(:run) { create(:secrets_manager_variable_migration_run) }

  describe 'associations' do
    it { is_expected.to belong_to(:namespace).required }
    it { is_expected.to belong_to(:user).optional }
    it { is_expected.to have_many(:items).class_name('SecretsManagement::CiVariablesMigration::Item') }
  end

  describe 'enums' do
    it { is_expected.to define_enum_for(:state).with_values(running: 0, finished: 1) }
  end

  describe 'one run per namespace' do
    it 'is enforced by the database' do
      duplicate = build(:secrets_manager_variable_migration_run, namespace: run.namespace)

      expect { duplicate.save! }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe 'loose foreign key on user_id' do
    it_behaves_like 'cleanup by a loose foreign key', on_delete: :async_nullify do
      let!(:parent) { create(:user) }
      let!(:model) { create(:secrets_manager_variable_migration_run, user: parent) }
    end
  end
end
