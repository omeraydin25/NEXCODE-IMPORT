# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::DevopsAdoption::Snapshots::CalculateAndSaveService, feature_category: :value_stream_management do
  let_it_be(:enabled_namespace, reload: true) { create :devops_adoption_enabled_namespace }

  let(:range_end) { Time.zone.now.end_of_month }
  let(:calculated_data) do
    {
      namespace: enabled_namespace.namespace,
      end_time: range_end,
      recorded_at: Time.zone.now,
      issue_opened: true,
      merge_request_opened: true,
      merge_request_approved: false,
      runner_configured: false,
      pipeline_succeeded: false,
      deploy_succeeded: false,
      total_projects_count: 3
    }
  end

  subject(:service) { described_class.new(enabled_namespace: enabled_namespace, range_end: range_end) }

  before do
    allow_next_instance_of(Analytics::DevopsAdoption::SnapshotCalculator) do |calculator|
      allow(calculator).to receive(:calculate).and_return(calculated_data)
    end
  end

  def month_snapshots
    Analytics::DevopsAdoption::Snapshot.for_namespaces(enabled_namespace.namespace_id).for_month(range_end)
  end

  context 'when no snapshot exists for the month' do
    it 'creates one from the calculated data' do
      expect { service.execute }.to change { month_snapshots.count }.from(0).to(1)

      expect(month_snapshots.first).to have_attributes(
        namespace_id: enabled_namespace.namespace_id, total_projects_count: 3
      )
    end
  end

  context 'when a snapshot for the month already exists' do
    let!(:existing_snapshot) do
      create :devops_adoption_snapshot, end_time: range_end, namespace: enabled_namespace.namespace,
        total_projects_count: 1
    end

    it 'passes it to the calculator and updates it instead of inserting another row' do
      expect_next_instance_of(Analytics::DevopsAdoption::SnapshotCalculator,
        enabled_namespace: enabled_namespace, range_end: range_end, snapshot: existing_snapshot) do |calculator|
        expect(calculator).to receive(:calculate).and_return(calculated_data)
      end

      expect { service.execute }.not_to change { month_snapshots.count }

      expect(existing_snapshot.reload.total_projects_count).to eq(3)
    end
  end

  it 'updates the same row when run twice for the same month' do
    described_class.new(enabled_namespace: enabled_namespace, range_end: range_end).execute

    expect { described_class.new(enabled_namespace: enabled_namespace, range_end: range_end).execute }
      .not_to raise_error

    expect(month_snapshots.count).to eq(1)
  end

  context 'when another job inserts the month between the lookup and the save' do
    it 'updates the concurrently inserted row instead of raising' do
      service.snapshot
      concurrent_snapshot = create :devops_adoption_snapshot, end_time: range_end,
        namespace: enabled_namespace.namespace, total_projects_count: 1

      expect(service.execute).to be_success
      expect(month_snapshots.count).to eq(1)
      expect(concurrent_snapshot.reload.total_projects_count).to eq(3)
    end

    context 'when the inserted row already recorded a metric as true' do
      before do
        allow(Analytics::DevopsAdoption::SnapshotCalculator).to receive(:new).and_call_original
      end

      it 'keeps that true without calculating the month a second time' do
        service.snapshot
        concurrent_snapshot = create :devops_adoption_snapshot, end_time: range_end,
          namespace: enabled_namespace.namespace, merge_request_approved: true

        expect(service.execute).to be_success
        expect(month_snapshots.count).to eq(1)
        expect(concurrent_snapshot.reload.merge_request_approved).to be(true)
        expect(Analytics::DevopsAdoption::SnapshotCalculator).to have_received(:new).once
      end
    end
  end
end
