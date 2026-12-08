# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::BackgroundMigration::BackfillMissingTicketStatusRows, feature_category: :team_planning do
  let(:issue_type_id) { 1 }
  let(:ticket_type_id) { 9 }
  let(:task_type_id) { 5 }
  let(:frozen_time) { Time.zone.parse('2026-01-01 12:00:00') }

  let!(:organization) { organizations_table.create!(name: 'org', path: 'org') }

  let!(:converted_group) { create_group('converted') }
  let!(:plain_group) { create_group('plain') }
  let!(:converted_subgroup) { create_subgroup(converted_group, 'converted-sub') }

  let!(:open_status) { create_status(converted_group, 'New') }
  let!(:closed_status) { create_status(converted_group, 'Complete') }
  let!(:duplicate_status) { create_status(converted_group, 'Duplicate') }
  let!(:issue_lifecycle) do
    create_lifecycle(converted_group, 'Default', open_status, closed_status, duplicate_status, issue_type_id)
  end

  let!(:open_ticket) { create_work_item(converted_group, 'open') }
  let!(:closed_ticket) { create_work_item(converted_group, 'closed', state_id: 2) }
  let!(:duplicate_ticket) do
    create_work_item(converted_group, 'duplicate', state_id: 2, duplicated_to_id: open_ticket.id)
  end

  let!(:ticket_in_subgroup) { create_work_item(converted_subgroup, 'nested') }
  let!(:ticket_with_row) { create_work_item(converted_group, 'has-row') }
  let!(:ticket_in_plain_group) { create_work_item(plain_group, 'plain') }
  let!(:issue_without_row) { create_work_item(converted_group, 'issue', work_item_type_id: issue_type_id) }

  let!(:existing_row) do
    current_statuses_table.create!(
      work_item_id: ticket_with_row.id, namespace_id: ticket_with_row.namespace_id,
      custom_status_id: closed_status.id, updated_at: frozen_time
    )
  end

  it 'gives tickets without a lifecycle of their own the Issue lifecycle default for their state' do
    perform_migration

    expect(status_row_for(open_ticket)).to have_attributes(custom_status_id: open_status.id, updated_at: frozen_time)
    expect(status_row_for(closed_ticket).custom_status_id).to eq(closed_status.id)
    expect(status_row_for(duplicate_ticket).custom_status_id).to eq(duplicate_status.id)
    expect(status_row_for(ticket_in_subgroup).custom_status_id).to eq(open_status.id)
  end

  context 'when the Ticket type has a lifecycle of its own' do
    let!(:ticket_open_status) { create_status(converted_group, 'Ticket new') }
    let!(:ticket_lifecycle) do
      create_lifecycle(converted_group, 'Tickets', ticket_open_status, closed_status, duplicate_status, ticket_type_id)
    end

    it 'uses that lifecycle' do
      perform_migration

      expect(status_row_for(open_ticket).custom_status_id).to eq(ticket_open_status.id)
    end
  end

  context 'when only another type has a lifecycle in the namespace' do
    let!(:task_only_group) { create_group('task-only') }
    let!(:task_open_status) { create_status(task_only_group, 'Task new') }
    let!(:task_lifecycle) do
      create_lifecycle(task_only_group, 'Tasks', task_open_status, task_open_status, task_open_status, task_type_id)
    end

    let!(:ticket_in_task_only_group) { create_work_item(task_only_group, 'task-only') }

    it 'uses that lifecycle' do
      perform_migration

      expect(status_row_for(ticket_in_task_only_group).custom_status_id).to eq(task_open_status.id)
    end
  end

  it 'leaves tickets that already have a row alone' do
    expect { perform_migration }.not_to change { existing_row.reload.attributes }
  end

  it 'skips tickets in namespaces without a custom lifecycle' do
    perform_migration

    expect(status_row_for(ticket_in_plain_group)).to be_nil
  end

  it 'skips other work item types' do
    perform_migration

    expect(status_row_for(issue_without_row)).to be_nil
  end

  it 'is idempotent' do
    perform_migration

    expect { perform_migration }
      .not_to change { current_statuses_table.order(:id).pluck(:work_item_id, :custom_status_id) }
  end

  def organizations_table
    table(:organizations)
  end

  def namespaces_table
    table(:namespaces)
  end

  def issues_table
    table(:issues)
  end

  def custom_statuses_table
    table(:work_item_custom_statuses)
  end

  def lifecycles_table
    table(:work_item_custom_lifecycles)
  end

  def type_lifecycles_table
    table(:work_item_type_custom_lifecycles)
  end

  def current_statuses_table
    table(:work_item_current_statuses)
  end

  def perform_migration
    described_class.new(
      start_cursor: [issues_table.minimum(:id)],
      end_cursor: [issues_table.maximum(:id)],
      batch_table: :issues,
      batch_column: :id,
      sub_batch_size: 2,
      pause_ms: 0,
      connection: ApplicationRecord.connection
    ).perform
  end

  def status_row_for(item)
    current_statuses_table.find_by(work_item_id: item.id)
  end

  def create_group(path)
    group = namespaces_table.create!(name: path, path: path, type: 'Group', organization_id: organization.id)
    group.update!(traversal_ids: [group.id])
    group
  end

  def create_subgroup(parent, path)
    subgroup = namespaces_table.create!(
      name: path, path: path, type: 'Group', parent_id: parent.id, organization_id: organization.id
    )
    subgroup.update!(traversal_ids: parent.traversal_ids + [subgroup.id])
    subgroup
  end

  def create_status(group, name)
    custom_statuses_table.create!(
      namespace_id: group.id, name: name, color: '#000000', created_at: frozen_time, updated_at: frozen_time
    )
  end

  def create_lifecycle(group, name, open, closed, duplicate, work_item_type_id)
    lifecycle = lifecycles_table.create!(
      namespace_id: group.id, name: name, default_open_status_id: open.id,
      default_closed_status_id: closed.id, default_duplicate_status_id: duplicate.id,
      created_at: frozen_time, updated_at: frozen_time
    )
    type_lifecycles_table.create!(
      namespace_id: group.id, work_item_type_id: work_item_type_id, lifecycle_id: lifecycle.id,
      created_at: frozen_time, updated_at: frozen_time
    )
    lifecycle
  end

  # @note Tickets are project-level work items: namespace_id is a project namespace under the group.
  def project_namespace_for(group)
    existing = namespaces_table.find_by(parent_id: group.id, type: 'Project')
    return existing if existing

    path = "#{group.path}-project"
    project_namespace = namespaces_table.create!(
      name: path, path: path, type: 'Project', parent_id: group.id, organization_id: organization.id
    )
    project_namespace.update!(traversal_ids: group.traversal_ids + [project_namespace.id])
    project_namespace
  end

  def create_work_item(group, key, attrs = {})
    issues_table.create!(
      { title: "#{group.path}-#{key}", namespace_id: project_namespace_for(group).id, work_item_type_id: ticket_type_id,
        state_id: 1, created_at: frozen_time }.merge(attrs)
    )
  end
end
