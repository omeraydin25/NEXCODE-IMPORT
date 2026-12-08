# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Geo::LogicalReplication::SubscriberStatus, :aggregate_failures,
  feature_category: :geo_replication do
  subject(:status) { described_class.new(connections: connections, error_tracker: error_tracker) }

  let(:error_tracker) do
    instance_double(Gitlab::Geo::LogicalReplication::ErrorCountTracker, recent_increase?: false)
  end

  let(:heartbeat) { nil }
  let(:connections) { [[fake_connection(subscriptions, heartbeat: heartbeat), 'main']] }
  let(:fresh_progress) { { 'caught_up' => 't', 'latest_end_age_seconds' => '20', 'last_msg_age_seconds' => '5' } }
  let(:subscriptions) { [subscription_row] }
  let(:subscription_row) { { subid: '16400', name: 'geo_subscription', progress: fresh_progress } }

  def ar_result(rows)
    ActiveRecord::Result.new(rows.first&.keys || [], rows.map(&:values))
  end

  def fake_connection(subscriptions, heartbeat: nil)
    instance_double(ActiveRecord::ConnectionAdapters::PostgreSQLAdapter).tap do |connection|
      allow(connection).to receive(:select_value) do |sql, _name|
        raise ArgumentError, "unexpected SQL: #{sql}" unless sql == described_class::PRIMARY_HEARTBEAT_AGE_SQL

        heartbeat
      end

      allow(connection).to receive(:select_all) do |sql, _name, binds = []|
        sub = subscriptions.find { |row| Integer(row[:subid]) == binds.first }

        case sql
        when described_class::SUBSCRIPTIONS_SQL
          ar_result(subscriptions.map do |row|
            { 'subid' => row[:subid], 'subname' => row[:name], 'subenabled' => row.fetch(:enabled, 't') }
          end)
        when described_class::APPLY_WORKER_PROGRESS_SQL then ar_result(Array.wrap(sub[:progress]))
        when described_class::ERROR_COUNT_SQL
          ar_result(sub.fetch(:stats, true) ? [{ 'error_count' => sub.fetch(:error_count, '0') }] : [])
        when described_class::SUBSCRIBED_RELATIONS_SQL
          ar_result(sub.fetch(:relations, [%w[public projects r]]).map do |nspname, relname, state|
            { 'nspname' => nspname, 'relname' => relname, 'srsubstate' => state }
          end)
        else
          raise ArgumentError, "unexpected SQL: #{sql}"
        end
      end
    end
  end

  def problem(text)
    "Logical replication subscription geo_subscription (main) #{text}"
  end

  context 'with no subscriptions' do
    let(:subscriptions) { [] }

    it 'has no lag and counts the missing main subscription as down' do
      expect(status.subscriptions).to eq([])
      expect(status.lag_seconds).to be_nil
      expect(status.subscribed?).to be(false)
      expect(status.problems).to eq([])
      expect(status.status_fields).to include(
        logical_replication_subscriptions_count: 0,
        logical_replication_subscriptions_down_count: 1
      )
    end
  end

  context 'with a subscription on the ci database only' do
    let(:main_connection) { fake_connection([], heartbeat: 500) }
    let(:ci_connection) do
      fake_connection([{ subid: '16600', name: 'geo_subscription', progress: fresh_progress }], heartbeat: 500)
    end

    let(:connections) { [[main_connection, 'main'], [ci_connection, 'ci']] }

    it 'has no site lag and counts the missing main subscription as down' do
      expect(status.subscribed?('main')).to be(false)
      expect(status.subscriptions.first.lag_seconds).to eq(0)
      expect(main_connection).not_to have_received(:select_value)
      expect(ci_connection).not_to have_received(:select_value)
      expect(status.lag_seconds).to be_nil
      expect(status.status_fields).to include(
        logical_replication_subscriptions_count: 1,
        logical_replication_subscriptions_down_count: 1
      )
    end
  end

  context 'with a disabled subscription' do
    let(:subscription_row) { { subid: '16400', name: 'geo_subscription', enabled: 'f', progress: nil } }

    it 'reports it as down' do
      expect(status.lag_seconds).to be_nil
      expect(status.subscribed?).to be(true)
      expect(status.problems).to eq([problem('is disabled.')])
      expect(status.status_fields[:logical_replication_subscriptions_down_count]).to eq(1)
    end
  end

  context 'with an enabled subscription and no apply-worker row' do
    let(:subscription_row) { { subid: '16400', name: 'geo_subscription', progress: nil } }

    it 'reports it as down' do
      expect(status.lag_seconds).to be_nil
      expect(status.subscriptions.first).to be_down
      expect(status.problems).to eq([problem('has no running apply worker.')])
      expect(status.status_fields[:logical_replication_subscriptions_down_count]).to eq(1)
    end
  end

  context 'when caught up and fresh' do
    let(:heartbeat) { 50 }

    it 'reports zero lag and no problems' do
      expect(status.lag_seconds).to eq(0)
      expect(status.problems).to eq([])
      expect(status.status_fields).to eq(
        logical_replication_subscriptions_count: 1,
        logical_replication_subscriptions_down_count: 0,
        logical_replication_subscription_errors_count: 0,
        logical_replication_relations_not_ready_count: 0
      )
    end

    it 'reads the primary heartbeat once' do
      2.times { status.lag_seconds }
      status.problems

      expect(connections.first.first).to have_received(:select_value)
        .with(described_class::PRIMARY_HEARTBEAT_AGE_SQL, described_class.name).once
    end

    context 'when the last message is exactly at the staleness limit' do
      let(:fresh_progress) do
        { 'caught_up' => 't', 'latest_end_age_seconds' => '20',
          'last_msg_age_seconds' => described_class::STREAM_STALE_SECONDS.to_s }
      end

      it 'reports zero lag and no problems' do
        expect(status.subscriptions.first).not_to be_stale
        expect(status.lag_seconds).to eq(0)
        expect(status.problems).to eq([])
      end
    end

    context 'when the last message is just past the staleness limit' do
      let(:fresh_progress) do
        { 'caught_up' => 't', 'latest_end_age_seconds' => '20',
          'last_msg_age_seconds' => (described_class::STREAM_STALE_SECONDS + 1).to_s }
      end

      it 'reports the heartbeat age and a stale stream' do
        expect(status.subscriptions.first).to be_stale
        expect(status.lag_seconds).to eq(50)
        expect(status.problems).to eq([problem('has not received data from the primary in 121 seconds.')])
      end
    end

    context 'when the heartbeat is exactly at the freshness limit' do
      let(:heartbeat) { described_class::HEARTBEAT_FRESH_SECONDS }

      it 'reports zero lag' do
        expect(status.lag_seconds).to eq(0)
      end
    end

    context 'when the primary heartbeat is old' do
      let(:heartbeat) { 200 }

      it 'reports the heartbeat age instead of zero' do
        expect(status.lag_seconds).to eq(200)
        expect(status.problems).to eq([])
      end
    end

    context 'with no heartbeat row' do
      let(:heartbeat) { nil }

      it 'reports zero lag' do
        expect(status.lag_seconds).to eq(0)
      end
    end

    context 'when the adapter returns typed values' do
      let(:subscription_row) do
        {
          subid: 16400, name: 'geo_subscription', enabled: true,
          progress: { 'caught_up' => true, 'latest_end_age_seconds' => 20, 'last_msg_age_seconds' => 5 }
        }
      end

      it 'reads them the same way' do
        expect(status.subscriptions.first).to have_attributes(
          database: 'main', subid: 16400, name: 'geo_subscription', enabled: true, worker_running: true,
          caught_up: true, latest_end_age_seconds: 20, last_msg_age_seconds: 5
        )
        expect(status.lag_seconds).to eq(0)
      end
    end
  end

  context 'when streaming a backlog' do
    let(:subscription_row) do
      {
        subid: '16400', name: 'geo_subscription',
        progress: { 'caught_up' => 'f', 'latest_end_age_seconds' => '20', 'last_msg_age_seconds' => '1' }
      }
    end

    context 'with a primary heartbeat' do
      let(:heartbeat) { 200 }

      it 'reports the heartbeat age as the lag without a problem' do
        expect(status.subscriptions.first.heartbeat_age_seconds).to eq(200)
        expect(status.lag_seconds).to eq(200)
        expect(status.problems).to eq([])
      end

      it 'reads the heartbeat once' do
        2.times { status.lag_seconds }
        status.problems

        expect(connections.first.first).to have_received(:select_value)
          .with(described_class::PRIMARY_HEARTBEAT_AGE_SQL, described_class.name).once
      end
    end

    context 'with no heartbeat row' do
      it 'falls back to the age of the latest end time' do
        expect(status.subscriptions.first.heartbeat_age_seconds).to be_nil
        expect(status.lag_seconds).to eq(20)
      end
    end

    context 'with a heartbeat but without a main connection' do
      let(:connections) { [[fake_connection(subscriptions, heartbeat: 200), 'ci']] }

      it 'has no heartbeat' do
        expect(status.subscriptions.first.heartbeat_age_seconds).to be_nil
        expect(connections.first.first).not_to have_received(:select_value)
      end
    end
  end

  context 'with a stale stream' do
    let(:subscription_row) do
      {
        subid: '16400', name: 'geo_subscription',
        progress: { 'caught_up' => 't', 'latest_end_age_seconds' => '300', 'last_msg_age_seconds' => '300' }
      }
    end

    it 'reports the lag and counts the subscription as down' do
      expect(status.lag_seconds).to eq(300)
      expect(status.subscriptions.first).to be_stale
      expect(status.problems).to eq([problem('has not received data from the primary in 300 seconds.')])
      expect(status.status_fields[:logical_replication_subscriptions_down_count]).to eq(1)
    end

    context 'with a primary heartbeat' do
      let(:heartbeat) { 200 }

      it 'reports the heartbeat age' do
        expect(status.lag_seconds).to eq(200)
        expect(status.subscriptions.first).to be_stale
      end
    end
  end

  context 'when the latest end time is unknown' do
    let(:subscription_row) do
      {
        subid: '16400', name: 'geo_subscription',
        progress: { 'caught_up' => 'f', 'latest_end_age_seconds' => nil, 'last_msg_age_seconds' => '30' }
      }
    end

    it 'falls back to the age of the last message' do
      expect(status.lag_seconds).to eq(30)
    end
  end

  context 'with a running worker that has received no messages' do
    let(:subscription_row) do
      {
        subid: '16400', name: 'geo_subscription',
        progress: { 'caught_up' => nil, 'latest_end_age_seconds' => nil, 'last_msg_age_seconds' => nil }
      }
    end

    it 'treats it as not receiving' do
      expect(status.lag_seconds).to be_nil
      expect(status.problems).to eq([problem('has not received data from the primary yet.')])
      expect(status.status_fields[:logical_replication_subscriptions_down_count]).to eq(1)
    end

    context 'with a primary heartbeat' do
      let(:heartbeat) { 200 }

      it 'reports the heartbeat age and still reports the problem' do
        expect(status.lag_seconds).to eq(200)
        expect(status.problems).to eq([problem('has not received data from the primary yet.')])
      end
    end
  end

  context 'with relations not ready' do
    let(:subscription_row) do
      {
        subid: '16400', name: 'geo_subscription', progress: fresh_progress,
        relations: [%w[public projects r], %w[public issues d]]
      }
    end

    it 'reports the tables not yet synchronized' do
      expect(status.problems).to eq([problem('has 1 of 2 tables not yet synchronized.')])
      expect(status.status_fields[:logical_replication_relations_not_ready_count]).to eq(1)
    end
  end

  context 'with new errors' do
    let(:subscription_row) { { subid: '16400', name: 'geo_subscription', progress: fresh_progress, error_count: '7' } }

    before do
      allow(error_tracker).to receive(:recent_increase?).with(database: 'main', subid: 16400, count: 7)
        .and_return(true)
    end

    it 'reports the errors' do
      expect(status.subscriptions.first.new_errors).to be(true)
      expect(status.problems).to eq([
        problem('reported new apply or sync errors (7 in total). Check the PostgreSQL log on the secondary.')
      ])
      expect(status.status_fields[:logical_replication_subscription_errors_count]).to eq(7)
    end
  end

  context 'without a statistics row' do
    let(:subscription_row) { { subid: '16400', name: 'geo_subscription', progress: fresh_progress, stats: false } }

    it 'reports an unknown error count' do
      expect(status.subscriptions.first.errors_count).to be_nil
      expect(status.status_fields[:logical_replication_subscription_errors_count]).to eq(0)
      expect(error_tracker).to have_received(:recent_increase?).with(database: 'main', subid: 16400, count: nil)
    end
  end

  context 'with a disabled subscription that also has unsynchronized tables' do
    let(:subscription_row) do
      {
        subid: '16400', name: 'geo_subscription', enabled: 'f', progress: nil,
        relations: [%w[public projects d]]
      }
    end

    it 'reports both, without the missing apply worker' do
      expect(status.problems).to eq([
        problem('is disabled.'),
        problem('has 1 of 1 tables not yet synchronized.')
      ])
    end
  end

  context 'with two subscriptions, one down' do
    let(:subscriptions) do
      [subscription_row, { subid: '16500', name: 'geo_subscription_2', progress: nil }]
    end

    it 'has no site lag' do
      expect(status.lag_seconds).to be_nil
      expect(status.status_fields[:logical_replication_subscriptions_count]).to eq(2)
      expect(status.status_fields[:logical_replication_subscriptions_down_count]).to eq(1)
      expect(status.problems).to eq([
        'Logical replication subscription geo_subscription_2 (main) has no running apply worker.'
      ])
    end
  end

  context 'with two running subscriptions on main' do
    let(:heartbeat) { 200 }
    let(:subscriptions) do
      [subscription_row, { subid: '16500', name: 'geo_subscription_2', progress: fresh_progress }]
    end

    it 'reads the primary heartbeat once for both' do
      expect(status.subscriptions.map(&:heartbeat_age_seconds)).to eq([200, 200])
      expect(connections.first.first).to have_received(:select_value)
        .with(described_class::PRIMARY_HEARTBEAT_AGE_SQL, described_class.name).once
    end
  end

  context 'with two databases' do
    let(:ci_progress) { { 'caught_up' => 'f', 'latest_end_age_seconds' => '45', 'last_msg_age_seconds' => '2' } }
    let(:main_connection) { fake_connection(subscriptions, heartbeat: heartbeat) }
    let(:ci_connection) { fake_connection([{ subid: '16600', name: 'geo_subscription', progress: ci_progress }]) }
    let(:connections) { [[main_connection, 'main'], [ci_connection, 'ci']] }
    let(:subscription_row) do
      {
        subid: '16400', name: 'geo_subscription',
        progress: { 'caught_up' => 'f', 'latest_end_age_seconds' => '20', 'last_msg_age_seconds' => '1' }
      }
    end

    context 'when the main heartbeat is behind the ci estimate' do
      let(:heartbeat) { 200 }

      it 'reads every database and reports the largest lag' do
        expect(status.subscribed?('main')).to be(true)
        expect(status.subscribed?('ci')).to be(true)
        expect(status.subscribed?('sec')).to be(false)
        expect(status.lag_seconds).to eq(200)
        expect(status.subscriptions.map(&:database)).to eq(%w[main ci])
      end

      it 'never reads the heartbeat on the ci database and uses its stream estimate' do
        expect(status.subscriptions.last).to have_attributes(heartbeat_age_seconds: nil, lag_seconds: 45)
        expect(ci_connection).not_to have_received(:select_value)
      end
    end

    context 'when the ci estimate is behind the main heartbeat' do
      let(:heartbeat) { 30 }

      it 'reports the ci estimate' do
        expect(status.lag_seconds).to eq(45)
      end
    end
  end

  it 'memoizes the subscriptions and samples the error tracker once per subscription' do
    2.times { status.problems }
    status.lag_seconds

    expect(error_tracker).to have_received(:recent_increase?).once
  end

  context 'with the default database connections' do
    subject(:status) { described_class.new }

    it 'finds no subscriptions' do
      expect(status.subscriptions).to eq([])
      expect(status.lag_seconds).to be_nil
    end

    it 'reads the subscriber catalogs on the primary, not a replica', :database_replica do
      load_balancer = ApplicationRecord.load_balancer
      allow(load_balancer).to receive(:read).and_call_original
      allow(load_balancer).to receive(:read_write).and_call_original

      status.subscriptions

      expect(load_balancer).to have_received(:read_write).at_least(:once)
      expect(load_balancer).not_to have_received(:read)
    end

    describe 'primary heartbeat' do
      def heartbeat_age
        ApplicationRecord.connection.select_value(described_class::PRIMARY_HEARTBEAT_AGE_SQL)
      end

      it 'is the age of the heartbeat row' do
        create(:geo_logical_replication_heartbeat, beat_at: 5.minutes.ago)

        expect(heartbeat_age).to be_within(5).of(300)
      end

      it 'is zero when the primary clock is ahead of the secondary' do
        create(:geo_logical_replication_heartbeat, beat_at: 1.minute.from_now)

        expect(heartbeat_age).to eq(0)
      end

      it 'is nil without a heartbeat row' do
        expect(heartbeat_age).to be_nil
      end
    end

    it 'reads a real subscription row' do
      ApplicationRecord.connection.execute('CREATE PUBLICATION geo_spec_pub')
      ApplicationRecord.connection.execute(<<~SQL)
        CREATE SUBSCRIPTION geo_spec_sub CONNECTION 'dbname=geo_spec_none'
        PUBLICATION geo_spec_pub WITH (connect = false)
      SQL

      expect(status.subscriptions.size).to eq(1)

      subscription = status.subscriptions.first

      expect(subscription).to have_attributes(database: 'main', name: 'geo_spec_sub', enabled: false)
      expect(subscription).to be_down
      expect(subscription.lag_seconds).to be_nil
      expect(status.lag_seconds).to be_nil
    end
  end
end
