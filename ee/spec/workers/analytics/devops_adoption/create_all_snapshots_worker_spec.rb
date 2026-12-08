# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::DevopsAdoption::CreateAllSnapshotsWorker, feature_category: :devops_reports do
  subject(:worker) { described_class.new }

  let_it_be(:organization) { create(:organization) }
  let_it_be(:other_organization) { create(:organization) }

  let_it_be(:enabled_namespace) do
    create(:devops_adoption_enabled_namespace, namespace: create(:group, organization: organization))
  end

  let_it_be(:second_enabled_namespace) do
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

  let_it_be(:calculated_organization) do
    create(:organization).tap do |org|
      create(:devops_adoption_enabled_namespace, namespace: create(:group, organization: org)).tap do |record|
        create(:devops_adoption_snapshot, namespace: record.namespace)
      end
    end
  end

  it_behaves_like 'an idempotent worker'

  it 'schedules one job per organization with pending enabled namespaces, in its organization context, ' \
    'each starting where the pending namespaces of the previous organizations end' do
    create(:organization)

    Sidekiq::Testing.fake! { worker.perform }

    jobs = Analytics::DevopsAdoption::CreateOrganizationSnapshotsWorker.jobs.map do |job|
      job.values_at('args', 'meta.organization_id')
    end

    expect(jobs).to match_array([
      [[organization.id, 0], organization.id],
      [[other_organization.id, 2], other_organization.id]
    ])
  end

  context 'when devops_adoption_snapshots_per_organization is disabled' do
    before do
      stub_feature_flags(devops_adoption_snapshots_per_organization: false)
    end

    it 'schedules the snapshot workers of every organization without an organization job' do
      jobs = []
      allow(Analytics::DevopsAdoption::CreateSnapshotWorker)
        .to receive(:perform_in) { |delay, id| jobs << [delay.to_i, id] }

      Sidekiq::Testing.fake! { worker.perform }

      expect(jobs.map(&:last))
        .to contain_exactly(enabled_namespace.id, second_enabled_namespace.id, other_enabled_namespace.id)
      expect(jobs.map(&:first)).to contain_exactly(0, 5, 10)
      expect(Analytics::DevopsAdoption::CreateOrganizationSnapshotsWorker.jobs).to be_empty
    end
  end
end
