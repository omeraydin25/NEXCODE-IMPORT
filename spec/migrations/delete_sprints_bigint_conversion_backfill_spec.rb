# frozen_string_literal: true

require 'spec_helper'
require_migration!

RSpec.describe DeleteSprintsBigintConversionBackfill, migration: :gitlab_main_org, feature_category: :team_planning do
  let(:batched_background_migrations) { table(:batched_background_migrations) }

  let!(:sprints_backfill) do
    create_copy_column_migration(table_name: :sprints, job_arguments: described_class::JOB_ARGUMENTS)
  end

  let!(:other_backfill) do
    create_copy_column_migration(table_name: :sprints, job_arguments: [%w[group_id], %w[group_id_convert_to_bigint]])
  end

  it 'deletes only the sprints bigint conversion backfill' do
    migrate!

    expect(batched_background_migrations.pluck(:id)).to contain_exactly(other_backfill.id)
  end

  private

  def create_copy_column_migration(table_name:, job_arguments:)
    batched_background_migrations.create!(
      job_class_name: described_class::MIGRATION,
      table_name: table_name,
      column_name: :id,
      job_arguments: job_arguments,
      batch_size: 20_000,
      sub_batch_size: 500,
      interval: 120,
      gitlab_schema: :gitlab_main_org,
      min_value: 1,
      max_value: 2,
      status: 3
    )
  end
end
