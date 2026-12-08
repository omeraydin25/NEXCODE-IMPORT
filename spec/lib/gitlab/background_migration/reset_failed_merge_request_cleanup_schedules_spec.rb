# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::BackgroundMigration::ResetFailedMergeRequestCleanupSchedules,
  feature_category: :code_review_workflow do
  let(:organizations) { table(:organizations) }
  let(:namespaces) { table(:namespaces) }
  let(:projects) { table(:projects) }
  let(:merge_requests) { table(:merge_requests) }
  let(:cleanup_schedules) { table(:merge_request_cleanup_schedules, primary_key: :merge_request_id) }

  let!(:organization) { organizations.create!(name: 'organization', path: 'organization') }
  let!(:namespace) { namespaces.create!(name: 'namespace', path: 'namespace', organization_id: organization.id) }
  let!(:project_namespace) do
    namespaces.create!(name: 'project', path: 'project', type: 'Project', organization_id: organization.id)
  end

  let!(:project) do
    projects.create!(
      name: 'project',
      path: 'project',
      namespace_id: namespace.id,
      project_namespace_id: project_namespace.id,
      organization_id: organization.id
    )
  end

  let(:original_scheduled_at) { 1.week.ago.change(usec: 0) }
  let(:original_completed_at) { 2.days.ago.change(usec: 0) }

  let!(:failed_in_first_sub_batch) { create_schedule(status: 3, failed_count: 4) }
  let!(:unstarted) { create_schedule(status: 0, failed_count: 1) }
  let!(:running) { create_schedule(status: 1, failed_count: 2) }
  let!(:completed) { create_schedule(status: 2, failed_count: 0, completed_at: original_completed_at) }
  let!(:failed) { create_schedule(status: 3, failed_count: 5) }
  let(:migration) do
    described_class.new(
      start_cursor: [cleanup_schedules.minimum(:merge_request_id)],
      end_cursor: [cleanup_schedules.maximum(:merge_request_id)],
      batch_table: :merge_request_cleanup_schedules,
      batch_column: :merge_request_id,
      sub_batch_size: 2,
      pause_ms: 0,
      connection: ApplicationRecord.connection
    )
  end

  def create_schedule(status:, failed_count:, completed_at: nil)
    merge_request = merge_requests.create!(
      target_project_id: project.id,
      source_project_id: project.id,
      target_branch: 'master',
      source_branch: "feature-#{merge_requests.count}"
    )

    cleanup_schedules.create!(
      merge_request_id: merge_request.id,
      project_id: project.id,
      status: status,
      failed_count: failed_count,
      scheduled_at: original_scheduled_at,
      completed_at: completed_at
    )
  end

  it 'resets failed schedules in every sub-batch so they are retried', :aggregate_failures do
    freeze_time do
      migration.perform

      [failed_in_first_sub_batch, failed].each do |schedule|
        schedule.reload
        expect(schedule.status).to eq(0)
        expect(schedule.failed_count).to eq(0)
        expect(schedule.scheduled_at).to eq(Time.current)
      end
    end
  end

  it 'does not write completed_at or updated_at on reset rows' do
    expect { migration.perform }
      .to not_change { failed.reload.completed_at }
      .and not_change { failed.reload.updated_at }
  end

  it 'does not change schedules in other statuses' do
    expect { migration.perform }
      .to not_change { unstarted.reload.attributes }
      .and not_change { running.reload.attributes }
      .and not_change { completed.reload.attributes }
  end

  it 'is idempotent' do
    migration.perform

    expect { migration.perform }.not_to change { failed.reload.attributes }
  end
end
