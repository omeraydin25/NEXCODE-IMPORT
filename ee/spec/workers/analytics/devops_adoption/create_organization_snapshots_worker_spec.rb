# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::DevopsAdoption::CreateOrganizationSnapshotsWorker, feature_category: :devops_reports do
  subject(:worker) { described_class.new }

  let_it_be(:organization) { create(:organization) }
  let_it_be(:other_organization) { create(:organization) }

  let_it_be(:enabled_namespace1) do
    create(:devops_adoption_enabled_namespace, namespace: create(:group, organization: organization))
  end

  let_it_be(:enabled_namespace2) do
    create(:devops_adoption_enabled_namespace, namespace: create(:group, organization: organization))
  end

  let_it_be(:calculated_enabled_namespace) do
    create(:devops_adoption_enabled_namespace, namespace: create(:group, organization: organization)).tap do |record|
      create(:devops_adoption_snapshot, namespace: record.namespace)
    end
  end

  let_it_be(:other_enabled_namespace) do
    create(:devops_adoption_enabled_namespace, namespace: create(:group, organization: other_organization))
  end

  it_behaves_like 'an idempotent worker' do
    let(:job_args) { [organization.id] }
  end

  # Rows inside one each_batch window carry no order, so the examples check the set of delays, not who gets which.
  def scheduled_jobs
    jobs = []
    allow(Analytics::DevopsAdoption::CreateSnapshotWorker)
      .to receive(:perform_in) { |delay, id| jobs << [delay.to_i, id] }

    yield

    jobs
  end

  it 'schedules workers 5 seconds apart for the pending enabled namespaces of the organization' do
    jobs = scheduled_jobs { worker.perform(organization.id) }

    expect(jobs.map(&:last)).to contain_exactly(enabled_namespace1.id, enabled_namespace2.id)
    expect(jobs.map(&:first)).to contain_exactly(0, 5)
  end

  it 'continues the schedule from the start index' do
    jobs = scheduled_jobs { worker.perform(organization.id, 2) }

    expect(jobs.map(&:first)).to contain_exactly(10, 15)
  end

  it 'schedules the snapshot workers in the organization context of the job' do
    Gitlab::ApplicationContext.with_context(organization: organization) do
      Sidekiq::Testing.fake! { worker.perform(organization.id) }
    end

    jobs = Analytics::DevopsAdoption::CreateSnapshotWorker.jobs.map do |job|
      job.values_at('args', 'meta.organization_id')
    end

    expect(jobs).to match_array([
      [[enabled_namespace1.id], organization.id],
      [[enabled_namespace2.id], organization.id]
    ])
  end

  context 'when the organization does not exist' do
    it 'schedules nothing' do
      expect(Analytics::DevopsAdoption::CreateSnapshotWorker).not_to receive(:perform_in)

      worker.perform(non_existing_record_id)
    end
  end

  context 'without an organization' do
    it 'schedules workers for the pending enabled namespaces of every organization' do
      jobs = scheduled_jobs { worker.perform(nil) }

      expect(jobs.map(&:last))
        .to contain_exactly(enabled_namespace1.id, enabled_namespace2.id, other_enabled_namespace.id)
      expect(jobs.map(&:first)).to contain_exactly(0, 5, 10)
    end
  end
end
