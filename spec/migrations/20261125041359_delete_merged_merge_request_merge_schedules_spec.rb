# frozen_string_literal: true

require 'spec_helper'

require_migration!

RSpec.describe DeleteMergedMergeRequestMergeSchedules, migration: :gitlab_main_org, feature_category: :code_review_workflow do
  let(:organizations) { table(:organizations) }
  let(:namespaces) { table(:namespaces) }
  let(:projects) { table(:projects) }
  let(:merge_requests) { table(:merge_requests) }
  let(:merge_schedules) { table(:merge_request_merge_schedules) }

  let!(:organization) { organizations.create!(name: 'organization', path: 'organization') }
  let!(:namespace) { namespaces.create!(name: 'namespace', path: 'namespace', organization_id: organization.id) }
  let!(:project) do
    projects.create!(
      name: 'project',
      path: 'project',
      namespace_id: namespace.id,
      project_namespace_id: namespace.id,
      organization_id: organization.id
    )
  end

  let!(:opened_schedule) { create_schedule(state_id: 1) }
  let!(:closed_schedule) { create_schedule(state_id: 2) }
  let!(:merged_schedule) { create_schedule(state_id: 3) }
  let!(:locked_schedule) { create_schedule(state_id: 4) }

  def create_schedule(state_id:)
    merge_request = merge_requests.create!(
      title: "MR in state #{state_id}",
      source_branch: "feature-#{state_id}",
      target_branch: 'master',
      target_project_id: project.id,
      state_id: state_id
    )

    merge_schedules.create!(merge_request_id: merge_request.id, project_id: project.id, merge_after: 1.day.ago)
  end

  describe '#up' do
    it 'deletes only the merge schedules of merged merge requests', :aggregate_failures do
      stub_const("#{described_class}::BATCH_SIZE", 2)

      migrate!

      expect(merge_schedules.where(id: merged_schedule.id)).to be_empty
      expect(merge_schedules.pluck(:id)).to contain_exactly(opened_schedule.id, closed_schedule.id, locked_schedule.id)
    end
  end

  describe '#down' do
    it 'is a no-op' do
      migrate!

      expect { schema_migrate_down! }.not_to change { merge_schedules.count }
    end
  end
end
