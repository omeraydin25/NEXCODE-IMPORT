# frozen_string_literal: true

require 'spec_helper'
require_migration!

RSpec.describe QueueEnableInheritedDuoAutoMode, migration: :gitlab_main_org, feature_category: :duo_agent_platform do
  let(:application_settings) { table(:application_settings) }
  let(:batched_migration) { described_class::MIGRATION }

  def current_values
    application_settings.order(:id).last.slice(:duo_auto_mode_enabled, :lock_duo_auto_mode_enabled).symbolize_keys
  end

  def queued_migration
    Gitlab::Database::BackgroundMigration::BatchedMigration.find_by(job_class_name: batched_migration)
  end

  context 'when the instance is off by default' do
    before do
      application_settings.create!(duo_auto_mode_enabled: false, lock_duo_auto_mode_enabled: false)
    end

    it 'turns the instance on by default and queues the migration with a cutoff', :freeze_time, :aggregate_failures do
      migrate!

      expect(current_values).to eq(duo_auto_mode_enabled: true, lock_duo_auto_mode_enabled: false)
      expect(batched_migration).to have_scheduled_batched_migration(
        gitlab_schema: :gitlab_main_org,
        table_name: :namespaces,
        column_name: :id,
        job_arguments: [Time.current.utc.iso8601(6)],
        batch_size: described_class::BATCH_SIZE,
        sub_batch_size: described_class::SUB_BATCH_SIZE
      )
    end

    context 'when rolled back before the migration changed any rows' do
      it 'restores the instance setting and removes the queued migration', :aggregate_failures do
        migrate!
        schema_migrate_down!

        expect(current_values).to eq(duo_auto_mode_enabled: false, lock_duo_auto_mode_enabled: false)
        expect(batched_migration).not_to have_scheduled_batched_migration
      end
    end

    context 'when rolled back after the migration changed rows' do
      it 'leaves the instance on by default and removes the queued migration', :aggregate_failures do
        migrate!
        queued_migration.batched_jobs.create!(min_value: 1, max_value: 1, batch_size: 1, sub_batch_size: 1)
        schema_migrate_down!

        expect(current_values).to eq(duo_auto_mode_enabled: true, lock_duo_auto_mode_enabled: false)
        expect(batched_migration).not_to have_scheduled_batched_migration
      end
    end
  end

  context 'when only an older application_settings row is off by default' do
    before do
      application_settings.create!(duo_auto_mode_enabled: false, lock_duo_auto_mode_enabled: false)
      application_settings.create!(duo_auto_mode_enabled: false, lock_duo_auto_mode_enabled: true)
    end

    it 'leaves the current row alone and queues nothing', :aggregate_failures do
      migrate!

      expect(current_values).to eq(duo_auto_mode_enabled: false, lock_duo_auto_mode_enabled: true)
      expect(batched_migration).not_to have_scheduled_batched_migration
    end
  end

  context 'when the instance is a GitLab Dedicated instance that is off by default' do
    before do
      application_settings.create!(
        duo_auto_mode_enabled: false, lock_duo_auto_mode_enabled: false, gitlab_dedicated_instance: true
      )
    end

    it 'leaves the instance off by default and queues nothing', :aggregate_failures do
      migrate!

      expect(current_values).to eq(duo_auto_mode_enabled: false, lock_duo_auto_mode_enabled: false)
      expect(batched_migration).not_to have_scheduled_batched_migration

      schema_migrate_down!

      expect(current_values).to eq(duo_auto_mode_enabled: false, lock_duo_auto_mode_enabled: false)
    end
  end

  context 'when the instance is always off' do
    before do
      application_settings.create!(duo_auto_mode_enabled: false, lock_duo_auto_mode_enabled: true)
    end

    it 'changes nothing and queues nothing', :aggregate_failures do
      migrate!

      expect(current_values).to eq(duo_auto_mode_enabled: false, lock_duo_auto_mode_enabled: true)
      expect(batched_migration).not_to have_scheduled_batched_migration
    end
  end

  context 'when the instance is already on by default' do
    before do
      application_settings.create!(duo_auto_mode_enabled: true, lock_duo_auto_mode_enabled: false)
    end

    it 'queues nothing and leaves the instance alone on down', :aggregate_failures do
      migrate!

      expect(batched_migration).not_to have_scheduled_batched_migration

      schema_migrate_down!

      expect(current_values).to eq(duo_auto_mode_enabled: true, lock_duo_auto_mode_enabled: false)
    end
  end

  context 'when there is no application_settings row' do
    it 'queues nothing' do
      migrate!

      expect(batched_migration).not_to have_scheduled_batched_migration
    end
  end
end
