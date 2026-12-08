# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::BackgroundOperation::DependencyFirewallPreventedPackagesDeleteExpired, :freeze_time,
  feature_category: :dependency_firewall do
  let_it_be(:project) { create(:project) }

  let(:prevented_packages) { Security::DependencyFirewallPreventedPackage }
  let(:expired) { described_class::RETENTION_PERIOD.ago - 1.day }
  let(:retained) { described_class::RETENTION_PERIOD.ago + 1.day }

  def operation(max_id: prevented_packages.maximum(:id))
    described_class.new(
      min_cursor: [prevented_packages.minimum(:id)],
      max_cursor: [max_id],
      batch_table: :dependency_firewall_prevented_packages,
      batch_column: :id,
      sub_batch_size: 2,
      pause_ms: 0,
      connection: ::ApplicationRecord.connection
    )
  end

  def create_package(last_blocked_at: nil, last_warned_at: nil)
    create(:dependency_firewall_prevented_package, project: project,
      last_blocked_at: last_blocked_at, last_warned_at: last_warned_at)
  end

  describe '#perform' do
    it 'deletes rows last blocked and warned before the retention period' do
      # Five eligible rows so more than one sub-batch (size 2) has to delete something.
      Array.new(3) { create_package(last_blocked_at: expired) }
      create_package(last_warned_at: expired)
      create_package(last_blocked_at: expired, last_warned_at: expired)

      operation.perform

      expect(prevented_packages.count).to eq(0)
    end

    it 'keeps rows blocked or warned within the retention period' do
      kept = [
        create_package(last_blocked_at: retained),
        create_package(last_blocked_at: expired, last_warned_at: retained),
        create_package(last_blocked_at: retained, last_warned_at: expired)
      ]
      create_package(last_blocked_at: expired)

      operation.perform

      expect(prevented_packages.all).to match_array(kept)
    end

    it 'leaves expired rows beyond the job cursor range for a later job' do
      in_range = create_package(last_blocked_at: expired)
      out_of_range = create_package(last_blocked_at: expired)

      operation(max_id: in_range.id).perform

      expect(prevented_packages.all).to contain_exactly(out_of_range)
    end
  end

  it 'uses the retention window the table declares' do
    policy = Gitlab::Database::RetentionPolicy.from_file(
      Rails.root.join('db/docs/data_retention/dependency_firewall_prevented_packages.yml')
    )

    expect(described_class::RETENTION_PERIOD).to eq(policy.retention_window.days)
  end
end
