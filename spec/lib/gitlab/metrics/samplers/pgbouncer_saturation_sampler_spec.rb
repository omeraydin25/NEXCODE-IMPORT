# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Metrics::Samplers::PgbouncerSaturationSampler, :clean_gitlab_redis_shared_state,
  feature_category: :scalability do
  let(:pool) { 'gitlabhq_production_sidekiq_urgent' }
  let(:other_pool) { 'gitlabhq_production_sidekiq' }
  let(:query) { 'max(gitlab_component_saturation:ratio{component="pgbouncer_async_primary_pool"})' }
  let(:other_query) { 'max(gitlab_component_saturation:ratio{component="pgbouncer_sidekiq_pool"})' }
  let(:client) { instance_double(Gitlab::PrometheusClient, ready?: true) }
  let(:gauge) { instance_double(Prometheus::Client::Gauge, set: nil) }
  let(:labels) { { database: 'main', pool: pool } }
  let(:verdict_class) { Gitlab::SidekiqMiddleware::Throttling::PoolVerdict }
  let(:lease_redis_key) { "gitlab:exclusive_lease:#{described_class::LEASE_KEY}" }
  let(:settings) do
    {
      prometheus_api_url: 'http://prometheus:9090',
      pgbouncer_saturation_sli_query: { main: { pool => query } },
      pgbouncer_saturation_slo: { main: { pool => 0.95 } },
      pgbouncer_saturation_recovery_slo: { main: { pool => 0.90 } }
    }
  end

  let(:two_pool_settings) do
    {
      prometheus_api_url: 'http://prometheus:9090',
      pgbouncer_saturation_sli_query: { main: { pool => query, other_pool => other_query } },
      pgbouncer_saturation_slo: { main: { pool => 0.95, other_pool => 0.95 } }
    }
  end

  let(:sampler) { described_class.new }

  before do
    allow(Gitlab::Database::LoadBalancing).to receive(:base_models).and_return([ApplicationRecord])
    stub_feature_flags(db_health_check_using_mimir_client: false)
    stub_application_setting(prometheus_alert_db_indicators_settings: settings)
    allow(Gitlab::PrometheusClient).to receive(:new).and_return(client)
    allow(client).to receive(:query).with(query).and_return([{ 'value' => [1, '0.97'] }])
    allow(Gitlab::Metrics).to receive(:gauge).and_call_original
    allow(Gitlab::Metrics).to receive(:gauge).with(:sidekiq_throttling_pool_verdict, anything).and_return(gauge)
  end

  def lease_holder
    Gitlab::Redis::SharedState.with { |redis| redis.get(lease_redis_key) }
  end

  def gap_after_stop(confirmed_at:)
    verdict_class.no_signal('gap',
      interrupted: verdict_class.new('stop', 'saturated', stopped_at: 1_700_000_000, stop_confirmed_at: confirmed_at))
  end

  def stored_ttl
    Gitlab::Redis::SharedState.with { |redis| redis.ttl("gitlab:sidekiq_throttling:pool_verdict:main:#{pool}") }
  end

  def take_lease_elsewhere
    Gitlab::ExclusiveLease.skipping_transaction_check do
      Gitlab::ExclusiveLease.new(described_class::LEASE_KEY, timeout: 90).try_obtain
    end
  end

  it_behaves_like 'metrics sampler', 'PGBOUNCER_SATURATION_SAMPLER'

  describe '#sample' do
    it 'stores the verdict with its reason and publishes the gauge' do
      sampler.sample

      expect(verdict_class.read(:main, pool)).to have_attributes(status: 'stop',
        reason: 'PgbouncerSaturation SLI condition not met')
      expect(gauge).to have_received(:set).with(labels, 1)
    end

    it 'takes the lease and keeps it between passes' do
      sampler.sample
      holder = lease_holder

      sampler.sample

      expect(holder).to be_present
      expect(lease_holder).to eq(holder)
      expect(client).to have_received(:query).twice
    end

    it 'logs the change from no signal to stop' do
      expect(Gitlab::AppJsonLogger).to receive(:info).with(hash_including(
        message: 'PgBouncer pool verdict changed', database: 'main', pool: pool,
        previous_status: 'no_signal', status: 'stop', signal_reason: 'PgbouncerSaturation SLI condition not met'))

      sampler.sample
    end

    it 'does not log when the verdict is unchanged' do
      verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated'))

      expect(Gitlab::AppJsonLogger).not_to receive(:info)

      sampler.sample
    end

    it 'keeps a stopped pool stopped between the two SLOs' do
      verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated'))
      allow(client).to receive(:query).with(query).and_return([{ 'value' => [1, '0.92'] }])

      sampler.sample

      expect(verdict_class.read(:main, pool).status).to eq('stop')
    end

    it 'keeps a stop interrupted by no signal stopped between the two SLOs' do
      verdict_class.write(:main, pool, gap_after_stop(confirmed_at: Time.current.to_i - 200))
      allow(client).to receive(:query).with(query).and_return([{ 'value' => [1, '0.92'] }])

      sampler.sample

      expect(verdict_class.read(:main, pool)).to have_attributes(status: 'stop', stopped_at: 1_700_000_000)
    end

    it 'judges a pool against the stop SLO again once the gap outlasts the carry' do
      verdict_class.write(:main, pool, gap_after_stop(confirmed_at: Time.current.to_i - 220))
      allow(client).to receive(:query).with(query).and_return([{ 'value' => [1, '0.92'] }])

      sampler.sample

      expect(verdict_class.read(:main, pool)).to have_attributes(status: 'normal', stopped_at: nil)
    end

    it 'judges a pool with no stop against the stop SLO' do
      verdict_class.write(:main, pool, verdict_class.no_signal('gap'))
      allow(client).to receive(:query).with(query).and_return([{ 'value' => [1, '0.92'] }])

      sampler.sample

      expect(verdict_class.read(:main, pool).status).to eq('normal')
    end

    it 'keeps the lease and the verdict for three passes' do
      sampler.sample

      Gitlab::Redis::SharedState.with do |redis|
        expect(redis.ttl(lease_redis_key)).to be_within(1).of(90)
        expect(redis.ttl("gitlab:sidekiq_throttling:pool_verdict:main:#{pool}")).to be_within(1).of(90)
      end
    end

    context 'with a longer sampling interval' do
      let(:sampler) { described_class.new(interval: 60) }

      it 'keeps the lease and the verdict for three of its passes' do
        sampler.sample

        Gitlab::Redis::SharedState.with do |redis|
          expect(redis.ttl(lease_redis_key)).to be_within(1).of(180)
          expect(redis.ttl("gitlab:sidekiq_throttling:pool_verdict:main:#{pool}")).to be_within(1).of(180)
        end
      end

      it 'carries a stop through no signal for seven of its passes' do
        verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated', stopped_at: 1_700_000_000))
        allow(client).to receive(:query).with(query).and_return([{ 'value' => [1, 'NaN'] }])

        sampler.sample

        expect(stored_ttl).to be_within(1).of(420)
      end

      it 'keeps a no signal verdict for three of its passes' do
        allow(client).to receive(:query).with(query).and_raise(Gitlab::PrometheusClient::ConnectionError)
        allow(Gitlab::ErrorTracking).to receive(:track_exception)

        sampler.sample

        Gitlab::Redis::SharedState.with do |redis|
          expect(redis.ttl("gitlab:sidekiq_throttling:pool_verdict:main:#{pool}")).to be_within(1).of(180)
        end
      end
    end

    context 'when the metrics backend fails' do
      let(:settings) { two_pool_settings }

      before do
        allow(client).to receive(:query).with(query)
          .and_raise(Gitlab::PrometheusClient::ConnectionError, 'timed out')
        allow(client).to receive(:query).with(other_query).and_return([{ 'value' => [1, '0.97'] }])
        verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated'))
        verdict_class.write(:main, other_pool, verdict_class.new('stop', 'saturated'))
      end

      it 'replaces stored stops with no signal and skips the remaining pools in that pass' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(an_instance_of(Gitlab::PrometheusClient::ConnectionError), database: 'main', pool: pool)

        expect { sampler.sample }.not_to raise_error

        expect(client).not_to have_received(:query).with(other_query)
        expect(verdict_class.read(:main, pool).status).to eq('no_signal')
        expect(verdict_class.read(:main, other_pool).status).to eq('no_signal')
        expect(gauge).to have_received(:set).with(labels, -1)
        expect(gauge).to have_received(:set).with({ database: 'main', pool: other_pool }, -1)
      end
    end

    context 'when the metrics backend answers with an error status' do
      let(:settings) { two_pool_settings }

      before do
        allow(client).to receive(:query).with(query)
          .and_raise(Gitlab::PrometheusClient::UnexpectedResponseError, '503 - unavailable')
        allow(client).to receive(:query).with(other_query).and_return([{ 'value' => [1, '0.97'] }])
        allow(Gitlab::ErrorTracking).to receive(:track_exception)
      end

      it 'skips the remaining pools in that pass' do
        sampler.sample

        expect(client).not_to have_received(:query).with(other_query)
        expect(verdict_class.read(:main, other_pool).status).to eq('no_signal')
      end

      context 'when the status rejects every query' do
        before do
          allow(client).to receive(:query).with(query)
            .and_raise(Gitlab::PrometheusClient::UnexpectedResponseError, '401 - unauthorized')
        end

        it 'skips the remaining pools in that pass' do
          sampler.sample

          expect(client).not_to have_received(:query).with(other_query)
        end
      end

      context 'when the status rejects only that pool query' do
        before do
          allow(client).to receive(:query).with(query)
            .and_raise(Gitlab::PrometheusClient::UnexpectedResponseError, '422 - execution: query timed out')
        end

        it 'loses only that pool and still evaluates the others' do
          sampler.sample

          expect(verdict_class.read(:main, pool).status).to eq('no_signal')
          expect(verdict_class.read(:main, other_pool).status).to eq('stop')
          expect(lease_holder).to be_present
        end
      end

      it 'leaves the lease to run out instead of handing it to another process' do
        sampler.sample

        expect(lease_holder).to be_present
        expect(Gitlab::Redis::SharedState.with { |redis| redis.ttl(lease_redis_key) }).to be_within(1).of(90)
        expect(take_lease_elsewhere).to be_falsey
      end

      it 'queries the backend again only after the lease runs out' do
        sampler.sample
        sampler.sample
        described_class.new.sample

        expect(client).to have_received(:query).with(query).once

        Gitlab::Redis::SharedState.with { |redis| redis.del(lease_redis_key) }
        described_class.new.sample

        expect(client).to have_received(:query).with(query).twice
      end
    end

    context 'when the metrics backend rejects one pool query' do
      let(:settings) { two_pool_settings }

      before do
        allow(client).to receive(:query).with(query)
          .and_raise(Gitlab::PrometheusClient::QueryError, 'parse error')
        allow(client).to receive(:query).with(other_query).and_return([{ 'value' => [1, '0.97'] }])
      end

      it 'loses only that pool and still evaluates the others' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(an_instance_of(Gitlab::PrometheusClient::QueryError), database: 'main', pool: pool)

        sampler.sample

        expect(verdict_class.read(:main, pool).status).to eq('no_signal')
        expect(verdict_class.read(:main, other_pool).status).to eq('stop')
      end
    end

    context 'when a pool fails for a reason other than the metrics backend' do
      let(:settings) { two_pool_settings }

      before do
        allow(client).to receive(:query).with(other_query).and_return([{ 'value' => [1, '0.97'] }])
        allow(verdict_class).to receive(:write).and_call_original
        allow(verdict_class).to receive(:write).with(:main, pool, anything).and_raise(ArgumentError)
        allow(Gitlab::ErrorTracking).to receive(:track_exception)
      end

      it 'still evaluates the other pools' do
        sampler.sample

        expect(client).to have_received(:query).with(other_query)
        expect(verdict_class.read(:main, other_pool).status).to eq('stop')
      end
    end

    context 'when writing the no signal verdict also fails' do
      before do
        allow(client).to receive(:query).and_raise(Gitlab::PrometheusClient::ConnectionError)
        allow(verdict_class).to receive(:write).and_raise(Redis::CannotConnectError)
      end

      it 'tracks both errors and still reports no signal' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).twice

        expect { sampler.sample }.not_to raise_error

        expect(gauge).to have_received(:set).with(labels, -1)
      end
    end

    context 'when another process holds the lease' do
      before do
        take_lease_elsewhere
      end

      it 'does not evaluate' do
        sampler.sample

        expect(client).not_to have_received(:query)
        expect(gauge).not_to have_received(:set)
      end
    end

    context 'when this process loses the lease' do
      it 'stops evaluating and marks its gauge series as no signal' do
        values = []
        allow(gauge).to receive(:set) { |set_labels, value| values << [set_labels, value] }

        sampler.sample
        Gitlab::Redis::SharedState.with { |redis| redis.del(lease_redis_key) }
        take_lease_elsewhere

        sampler.sample

        expect(client).to have_received(:query).once
        expect(values).to eq([[labels, 1], [labels, -1]])
      end
    end

    context 'when the lease check raises' do
      before do
        lease = instance_double(Gitlab::ExclusiveLease)
        allow(lease).to receive(:renew).and_raise(Redis::CannotConnectError)
        allow(Gitlab::ExclusiveLease).to receive(:new).and_call_original
        allow(Gitlab::ExclusiveLease).to receive(:new).with(described_class::LEASE_KEY, timeout: 90).and_return(lease)
      end

      it 'tracks the error instead of stopping the sampler thread' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(an_instance_of(Redis::CannotConnectError))

        expect { sampler.sample }.not_to raise_error
      end
    end

    shared_examples 'does not take the lease' do
      it 'returns before asking for the lease' do
        sampler.sample

        expect(lease_holder).to be_nil
        expect(client).not_to have_received(:query)
      end
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(sidekiq_throttling_pgbouncer_evaluator: false)
      end

      it_behaves_like 'does not take the lease'

      it 'marks the series it reported earlier as no signal' do
        stub_feature_flags(sidekiq_throttling_pgbouncer_evaluator: true)
        sampler.sample
        stub_feature_flags(sidekiq_throttling_pgbouncer_evaluator: false)

        sampler.sample

        expect(gauge).to have_received(:set).with(labels, 1).ordered
        expect(gauge).to have_received(:set).with(labels, -1).ordered
      end
    end

    context 'when no pool is configured' do
      let(:settings) { { prometheus_api_url: 'http://prometheus:9090' } }

      it_behaves_like 'does not take the lease'
    end

    context 'when the metrics client cannot be built' do
      before do
        stub_feature_flags(db_health_check_using_mimir_client: true)
        stub_env('GITLAB_MIMIR_AUTH_USER', nil)
      end

      it_behaves_like 'does not take the lease'
    end
  end

  describe 'attributing a stopped pool' do
    let(:activity) { instance_double(Gitlab::Database::StatActivity) }
    let(:last_four) { { pool => { 'WorkerA' => 9, 'WorkerB' => 9, 'WorkerC' => 2 } } }
    let(:last_one) { { pool => { 'WorkerC' => 3, 'WorkerA' => 1 } } }

    before do
      allow(Gitlab::Database::StatActivity).to receive(:new).with(:main).and_return(activity)
      allow(activity).to receive(:non_idle_connections_by_db).with(4).and_return(last_four)
      allow(activity).to receive(:non_idle_connections_by_db).with(1).and_return(last_one)
    end

    it 'stores every tied leader of the last four samples and the leader of the last sample' do
      sampler.sample

      expect(verdict_class.read(:main, pool)).to have_attributes(
        status: 'stop', leaders: %w[WorkerA WorkerB], leaders_last_sample: %w[WorkerC])
    end

    context 'with two stopped pools on one database' do
      let(:settings) { two_pool_settings }

      before do
        allow(client).to receive(:query).with(other_query).and_return([{ 'value' => [1, '0.97'] }])
      end

      it 'reads the activity samples once per window in a pass' do
        sampler.sample

        expect(activity).to have_received(:non_idle_connections_by_db).with(4).once
        expect(activity).to have_received(:non_idle_connections_by_db).with(1).once
      end
    end

    it 'reads the activity samples again in the next pass' do
      sampler.sample
      sampler.sample

      expect(activity).to have_received(:non_idle_connections_by_db).with(4).twice
    end

    it 'reads the activity samples for the stopped pool' do
      sampler.sample

      expect(activity).to have_received(:non_idle_connections_by_db).with(4).once
      expect(activity).to have_received(:non_idle_connections_by_db).with(1).once
    end

    it 'logs a change of leaders while the pool stays stopped' do
      verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated', leaders: %w[WorkerC]))

      expect(Gitlab::AppJsonLogger).to receive(:info).with(hash_including(
        message: 'PgBouncer pool leaders changed', previous_status: 'stop', status: 'stop',
        leaders: %w[WorkerA WorkerB], leaders_last_sample: %w[WorkerC]))

      sampler.sample
    end

    it 'does not log when the leaders are unchanged' do
      verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated', leaders: %w[WorkerA WorkerB]))

      expect(Gitlab::AppJsonLogger).not_to receive(:info)

      sampler.sample
    end

    context 'without activity samples for the pool' do
      using RSpec::Parameterized::TableSyntax

      where(:case_name, :samples) do
        'pool missing'         | {}
        'too few samples'      | { 'gitlabhq_production_sidekiq_urgent' => {} }
        'only idle connections' | { 'gitlabhq_production_sidekiq_urgent' => { 'WorkerA' => 0 } }
      end

      with_them do
        let(:last_four) { samples }
        let(:last_one) { samples }

        it 'keeps the stop verdict with no leaders' do
          sampler.sample

          expect(verdict_class.read(:main, pool)).to have_attributes(
            status: 'stop', leaders: [], leaders_last_sample: [])
        end
      end
    end

    context 'when reading the activity samples fails' do
      before do
        allow(activity).to receive(:non_idle_connections_by_db).and_raise(Redis::CannotConnectError)
      end

      it 'tracks the error once per window and keeps the stop verdict with no leaders' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(an_instance_of(Redis::CannotConnectError), database: 'main').twice

        sampler.sample

        expect(verdict_class.read(:main, pool)).to have_attributes(status: 'stop', leaders: [])
      end

      context 'with two stopped pools on one database' do
        let(:settings) { two_pool_settings }

        before do
          allow(client).to receive(:query).with(other_query).and_return([{ 'value' => [1, '0.97'] }])
        end

        it 'does not retry the failed read for the second pool' do
          expect(Gitlab::ErrorTracking).to receive(:track_exception).twice

          sampler.sample

          expect(verdict_class.read(:main, other_pool)).to have_attributes(status: 'stop', leaders: [])
        end
      end
    end

    context 'when the pool is not stopped' do
      before do
        allow(client).to receive(:query).with(query).and_return([{ 'value' => [1, '0.5'] }])
      end

      it 'does not read the activity samples' do
        sampler.sample

        expect(Gitlab::Database::StatActivity).not_to have_received(:new)
        expect(verdict_class.read(:main, pool)).to have_attributes(status: 'normal', leaders: [], stopped_at: nil)
      end
    end

    context 'when a pool that was not stopped has no signal' do
      before do
        verdict_class.write(:main, pool, verdict_class.new('normal', 'healthy'))
        allow(client).to receive(:query).with(query).and_return([{ 'value' => [1, 'NaN'] }])
      end

      it 'does not read the activity samples or start a stop' do
        sampler.sample

        expect(Gitlab::Database::StatActivity).not_to have_received(:new)
        expect(verdict_class.read(:main, pool)).to have_attributes(status: 'no_signal', stopped_at: nil)
      end
    end

    context 'when the shadow feature flag is disabled' do
      before do
        stub_feature_flags(sidekiq_throttling_pgbouncer_shadow: false)
      end

      it 'stores the stop without leaders and does not read the activity samples' do
        sampler.sample

        expect(Gitlab::Database::StatActivity).not_to have_received(:new)
        expect(verdict_class.read(:main, pool)).to have_attributes(status: 'stop', leaders: [])
        expect(verdict_class.read(:main, pool).stopped_at).to be_present
      end
    end
  end

  describe 'timing a stop' do
    it 'records when a new stop begins' do
      travel_to(Time.zone.at(1_700_000_000)) { sampler.sample }

      expect(verdict_class.read(:main, pool).stopped_at).to eq(1_700_000_000)
    end

    it 'records each pass that confirms the stop' do
      verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated', stopped_at: 1_700_000_000))

      travel_to(Time.zone.at(1_700_000_300)) { sampler.sample }

      expect(verdict_class.read(:main, pool)).to have_attributes(stopped_at: 1_700_000_000,
        stop_confirmed_at: 1_700_000_300)
      expect(stored_ttl).to be_within(1).of(90)
    end

    it 'keeps a no signal verdict that carries a stop for the length of the carry' do
      verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated', stopped_at: 1_700_000_000))
      allow(client).to receive(:query).with(query).and_return([{ 'value' => [1, 'NaN'] }])

      sampler.sample

      expect(stored_ttl).to be_within(1).of(210)
    end

    it 'keeps the start time while the pool stays stopped' do
      verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated', stopped_at: 1_700_000_000))

      travel_to(Time.zone.at(1_700_000_300)) { sampler.sample }

      expect(verdict_class.read(:main, pool).stopped_at).to eq(1_700_000_000)
    end

    it 'logs how long the pool was stopped when it recovers' do
      verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated', stopped_at: 1_700_000_000))
      allow(client).to receive(:query).with(query).and_return([{ 'value' => [1, '0.5'] }])

      expect(Gitlab::AppJsonLogger).to receive(:info).with(hash_including(
        previous_status: 'stop', status: 'normal', stop_duration_s: 420.0))

      travel_to(Time.zone.at(1_700_000_420)) { sampler.sample }
    end

    it 'does not log a duration when the stop ends in no signal' do
      verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated', stopped_at: 1_700_000_000))
      allow(client).to receive(:query).with(query).and_return([{ 'value' => [1, 'NaN'] }])

      expect(Gitlab::AppJsonLogger).to receive(:info).with(hash_excluding(:stop_duration_s))

      sampler.sample
    end

    it 'clears the start time when the pool recovers' do
      verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated', stopped_at: 1_700_000_000))
      allow(client).to receive(:query).with(query).and_return([{ 'value' => [1, '0.5'] }])

      sampler.sample

      expect(verdict_class.read(:main, pool)).to have_attributes(status: 'normal', stopped_at: nil)
    end

    it 'keeps the start time through a no signal pass' do
      verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated', stopped_at: 1_700_000_000))
      allow(client).to receive(:query).with(query).and_return([{ 'value' => [1, 'NaN'] }])

      sampler.sample

      expect(verdict_class.read(:main, pool)).to have_attributes(status: 'no_signal', stopped_at: 1_700_000_000)
    end

    it 'keeps the start time when the metrics backend fails' do
      verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated', stopped_at: 1_700_000_000))
      allow(client).to receive(:query).with(query).and_raise(Gitlab::PrometheusClient::ConnectionError)
      allow(Gitlab::ErrorTracking).to receive(:track_exception)

      sampler.sample

      expect(verdict_class.read(:main, pool)).to have_attributes(status: 'no_signal', stopped_at: 1_700_000_000)
    end

    it 'drops a stale carried stop when the metrics backend fails' do
      verdict_class.write(:main, pool, gap_after_stop(confirmed_at: Time.current.to_i - 220))
      allow(client).to receive(:query).with(query).and_raise(Gitlab::PrometheusClient::ConnectionError)
      allow(Gitlab::ErrorTracking).to receive(:track_exception)

      sampler.sample

      expect(verdict_class.read(:main, pool)).to have_attributes(status: 'no_signal', stopped_at: nil)
      expect(stored_ttl).to be_within(1).of(90)
    end

    it 'still writes no signal when the stored verdict cannot be read' do
      verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated', stopped_at: 1_700_000_000))
      allow(verdict_class).to receive(:read).and_raise(Redis::CannotConnectError)
      allow(Gitlab::ErrorTracking).to receive(:track_exception)

      sampler.sample

      stored = Gitlab::Redis::SharedState.with { |redis| redis.get("gitlab:sidekiq_throttling:pool_verdict:main:#{pool}") }
      expect(Gitlab::Json::SafeParser.parse(stored)).to include('status' => 'no_signal', 'stopped_at' => nil)
    end

    it 'continues the stop after a no signal gap' do
      verdict_class.write(:main, pool, gap_after_stop(confirmed_at: Time.current.to_i))

      sampler.sample

      expect(verdict_class.read(:main, pool)).to have_attributes(status: 'stop', stopped_at: 1_700_000_000)
    end

    it 'logs the whole duration when the pool recovers after a no signal gap' do
      verdict_class.write(:main, pool, gap_after_stop(confirmed_at: 1_700_000_500))
      allow(client).to receive(:query).with(query).and_return([{ 'value' => [1, '0.5'] }])

      expect(Gitlab::AppJsonLogger).to receive(:info).with(hash_including(
        previous_status: 'no_signal', status: 'normal', stop_duration_s: 600.0))

      travel_to(Time.zone.at(1_700_000_600)) { sampler.sample }
    end

    it 'does not log a duration for a stop stored without a start time' do
      verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated'))
      allow(client).to receive(:query).with(query).and_return([{ 'value' => [1, '0.5'] }])

      expect(Gitlab::AppJsonLogger).to receive(:info).with(hash_excluding(:stop_duration_s))

      sampler.sample
    end
  end

  describe 'stopping the sampler' do
    it 'releases the lease it holds' do
      sampler.sample

      sampler.send(:stop_working)

      expect(lease_holder).to be_nil
    end

    it 'tracks an error from releasing the lease instead of raising it' do
      sampler.sample
      allow(Gitlab::ExclusiveLease).to receive(:cancel).and_raise(Redis::CannotConnectError)

      expect(Gitlab::ErrorTracking).to receive(:track_exception).with(an_instance_of(Redis::CannotConnectError))

      expect { sampler.send(:stop_working) }.not_to raise_error
    end

    it 'leaves a lease held by another process alone' do
      other_uuid = take_lease_elsewhere
      sampler.sample

      sampler.send(:stop_working)

      expect(lease_holder).to eq(other_uuid)
    end
  end
end
