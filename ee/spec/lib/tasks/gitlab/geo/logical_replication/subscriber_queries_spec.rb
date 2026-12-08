# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Tasks::Gitlab::Geo::LogicalReplication::SubscriberQueries, feature_category: :geo_replication do
  # Runs the real SQL against the test database, so a renamed catalog column fails here.
  describe 'against the test database' do
    let(:connection) { ApplicationRecord.connection.raw_connection }

    it 'SUBSCRIPTIONS_SQL returns no rows' do
      expect(connection.exec_params(described_class::SUBSCRIPTIONS_SQL, []).values).to be_empty
    end

    it 'APPLY_WORKER_PROGRESS_SQL returns no rows for an unknown subid' do
      expect(connection.exec_params(described_class::APPLY_WORKER_PROGRESS_SQL, [0]).values).to be_empty
    end

    it 'APPLY_WORKER_PROGRESS_SQL returns no ages for infinite timestamps' do
      # A freshly started apply worker can report -infinity, which ::integer cannot hold.
      fake_view = <<~SQL.squish
        (SELECT 1::oid AS subid, NULL::oid AS relid, NULL::integer AS leader_pid, 1 AS pid,
          '0/1'::pg_lsn AS received_lsn, '0/1'::pg_lsn AS latest_end_lsn,
          '-infinity'::timestamptz AS latest_end_time, '-infinity'::timestamptz AS last_msg_receipt_time) AS fake
      SQL
      sql = described_class::APPLY_WORKER_PROGRESS_SQL.sub('pg_catalog.pg_stat_subscription', fake_view)

      expect(sql).not_to eq(described_class::APPLY_WORKER_PROGRESS_SQL)
      expect(connection.exec_params(sql, [1]).to_a).to eq([
        { 'caught_up' => true, 'latest_end_age_seconds' => nil, 'last_msg_age_seconds' => nil }
      ])
    end

    it 'APPLY_WORKER_PROGRESS_SQL clamps ages to zero when the primary clock is ahead' do
      fake_view = <<~SQL.squish
        (SELECT 1::oid AS subid, NULL::oid AS relid, NULL::integer AS leader_pid, 1 AS pid,
          '0/1'::pg_lsn AS received_lsn, '0/1'::pg_lsn AS latest_end_lsn,
          now() + interval '1 minute' AS latest_end_time, now() AS last_msg_receipt_time) AS fake
      SQL
      sql = described_class::APPLY_WORKER_PROGRESS_SQL.sub('pg_catalog.pg_stat_subscription', fake_view)

      expect(connection.exec_params(sql, [1]).to_a).to eq([
        { 'caught_up' => true, 'latest_end_age_seconds' => 0, 'last_msg_age_seconds' => 0 }
      ])
    end

    context 'with stopped, tablesync and parallel apply workers beside the leader apply worker' do
      def stat_subscription(leader: true)
        stopped_worker = "(NULL::oid, NULL::integer, NULL::integer, interval '40 seconds')"
        tablesync_worker = "(1::oid, NULL::integer, 2, interval '20 seconds')"
        parallel_apply_worker = "(NULL::oid, 1, 3, interval '30 seconds')"
        leader_worker = "(NULL::oid, NULL::integer, 1, interval '10 seconds')"

        rows = [stopped_worker, tablesync_worker, parallel_apply_worker]
        rows << leader_worker if leader

        <<~SQL.squish
          (SELECT 1::oid AS subid, relid, leader_pid, pid,
            '0/1'::pg_lsn AS received_lsn, '0/1'::pg_lsn AS latest_end_lsn,
            now() - age AS latest_end_time, now() - age AS last_msg_receipt_time
           FROM (VALUES #{rows.join(', ')}) AS workers (relid, leader_pid, pid, age)) AS fake
        SQL
      end

      def run(sql, view)
        connection.exec_params(sql.sub('pg_catalog.pg_stat_subscription', view), [1]).to_a
      end

      it 'APPLY_WORKER_PROGRESS_SQL reads only the leader apply worker' do
        expect(run(described_class::APPLY_WORKER_PROGRESS_SQL, stat_subscription)).to eq([
          { 'caught_up' => true, 'latest_end_age_seconds' => 10, 'last_msg_age_seconds' => 10 }
        ])
      end

      it 'APPLY_WORKER_SQL is true only with a running leader apply worker', :aggregate_failures do
        expect(run(described_class::APPLY_WORKER_SQL, stat_subscription)).to eq([{ 'running' => true }])
        expect(run(described_class::APPLY_WORKER_SQL, stat_subscription(leader: false))).to eq([{ 'running' => false }])
      end
    end

    it 'ERROR_COUNT_SQL and SUBSCRIBED_RELATIONS_SQL run' do
      expect(connection.exec_params(described_class::ERROR_COUNT_SQL, [0]).values).to be_empty
      expect(connection.exec_params(described_class::SUBSCRIBED_RELATIONS_SQL, [0]).values).to be_empty
    end
  end

  it 'ReadinessCheck still exposes the moved constants' do
    readiness_check = Tasks::Gitlab::Geo::LogicalReplication::ReadinessCheck

    expect(readiness_check::APPLY_WORKER_SQL).to eq(described_class::APPLY_WORKER_SQL)
    expect(readiness_check::ERROR_COUNT_SQL).to eq(described_class::ERROR_COUNT_SQL)
    expect(readiness_check::SUBSCRIBED_RELATIONS_SQL).to eq(described_class::SUBSCRIBED_RELATIONS_SQL)
  end
end
