# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Database::HealthStatus::Indicators::PgbouncerSaturation, :aggregate_failures,
  feature_category: :scalability do
  using RSpec::Parameterized::TableSyntax

  let(:pool) { 'gitlabhq_production_sidekiq_urgent' }
  let(:query) { 'max(gitlab_component_saturation:ratio{component="pgbouncer_async_primary_pool"})' }
  let(:connection_name) { :main }
  let(:load_balancer) { instance_double(Gitlab::Database::LoadBalancing::LoadBalancer, name: connection_name) }
  let(:connection) { instance_double(Gitlab::Database::LoadBalancing::ConnectionProxy, load_balancer: load_balancer) }
  let(:context) { Gitlab::Database::HealthStatus::Context.new(described_class, connection, []) }
  let(:stopped) { false }
  let(:client) { instance_double(Gitlab::PrometheusClient, ready?: true) }
  let(:prometheus_url) { 'http://prometheus:9090' }
  let(:settings) do
    {
      prometheus_api_url: prometheus_url,
      pgbouncer_saturation_sli_query: { main: { pool => query } },
      pgbouncer_saturation_slo: { main: { pool => 0.95 } },
      pgbouncer_saturation_recovery_slo: { main: { pool => 0.90 } }
    }
  end

  subject(:signal) { described_class.new(context, pool: pool, stopped: stopped).evaluate }

  before do
    stub_feature_flags(db_health_check_using_mimir_client: false)
    stub_application_setting(prometheus_alert_db_indicators_settings: settings)
    allow(Gitlab::PrometheusClient).to receive(:new).and_return(client)
  end

  def stub_sli(*values)
    allow(client).to receive(:query).with(query).and_return(values.map { |value| { 'value' => [1, value] } })
  end

  describe '#evaluate' do
    context 'when the previous verdict was not stop' do
      where(:sli, :signal_class) do
        '0.5'   | Gitlab::Database::HealthStatus::Signals::Normal
        '0.94'  | Gitlab::Database::HealthStatus::Signals::Normal
        '0.95'  | Gitlab::Database::HealthStatus::Signals::Stop
        '0.97'  | Gitlab::Database::HealthStatus::Signals::Stop
      end

      with_them do
        it 'stops at the stop SLO' do
          stub_sli(sli)

          expect(signal).to be_a(signal_class)
        end
      end
    end

    context 'when the previous verdict was stop' do
      let(:stopped) { true }

      where(:sli, :signal_class) do
        '0.97' | Gitlab::Database::HealthStatus::Signals::Stop
        '0.92' | Gitlab::Database::HealthStatus::Signals::Stop
        '0.90' | Gitlab::Database::HealthStatus::Signals::Stop
        '0.89' | Gitlab::Database::HealthStatus::Signals::Normal
      end

      with_them do
        it 'stays stopped until the recovery SLO' do
          stub_sli(sli)

          expect(signal).to be_a(signal_class)
        end
      end
    end

    it 'uses the highest value when the query returns one series per node' do
      stub_sli('0.2', '0.98', '0.4')

      expect(signal).to be_a(Gitlab::Database::HealthStatus::Signals::Stop)
    end

    it 'ignores NaN and other values that are not numbers' do
      stub_sli('NaN', '-Inf', 'junk', '0.97')

      expect(signal).to be_a(Gitlab::Database::HealthStatus::Signals::Stop)
    end

    it 'treats +Inf from any node as saturated' do
      stub_sli('0.3', '+Inf')

      expect(signal).to be_a(Gitlab::Database::HealthStatus::Signals::Stop)
    end

    context 'when the query returns no usable value' do
      where(:result) do
        [
          [nil],
          [[]],
          [[{}]],
          [[{ 'value' => [1, 'NaN'] }]],
          [[{ 'value' => [1, '-Inf'] }]],
          [['not a hash']]
        ]
      end

      with_them do
        it 'returns Unknown' do
          allow(client).to receive(:query).with(query).and_return(result)

          expect(signal).to be_a(Gitlab::Database::HealthStatus::Signals::Unknown)
          expect(signal.reason).to include('can not be calculated')
        end
      end
    end

    it 'gives the client short timeouts' do
      stub_sli('0.5')

      signal

      expect(Gitlab::PrometheusClient).to have_received(:new)
        .with(prometheus_url, allow_local_requests: true, verify: true, open_timeout: 2, read_timeout: 5)
    end

    context 'when another database has no query of its own' do
      let(:connection_name) { :sec }

      it 'does not fall back to the main query' do
        expect(client).not_to receive(:query)

        expect(signal).to be_a(Gitlab::Database::HealthStatus::Signals::Unknown)
        expect(signal.reason).to include('SLI query is not configured')
      end
    end

    context 'when the recovery SLO is missing for a stopped pool' do
      let(:stopped) { true }

      let(:settings) do
        {
          prometheus_api_url: prometheus_url,
          pgbouncer_saturation_sli_query: { main: { pool => query } },
          pgbouncer_saturation_slo: { main: { pool => 0.95 } }
        }
      end

      where(:sli, :signal_class) do
        '0.97' | Gitlab::Database::HealthStatus::Signals::Stop
        '0.92' | Gitlab::Database::HealthStatus::Signals::Normal
      end

      with_them do
        it 'uses the stop SLO instead of losing the verdict' do
          stub_sli(sli)

          expect(signal).to be_a(signal_class)
        end
      end
    end

    context 'when the recovery SLO is above the stop SLO' do
      let(:stopped) { true }

      let(:settings) do
        {
          prometheus_api_url: prometheus_url,
          pgbouncer_saturation_sli_query: { main: { pool => query } },
          pgbouncer_saturation_slo: { main: { pool => 0.95 } },
          pgbouncer_saturation_recovery_slo: { main: { pool => 0.97 } }
        }
      end

      it 'uses the stop SLO, so a stopped pool cannot recover above it' do
        stub_sli('0.96')

        expect(signal).to be_a(Gitlab::Database::HealthStatus::Signals::Stop)
      end
    end

    context 'when the stop SLO is missing' do
      let(:settings) do
        {
          prometheus_api_url: prometheus_url,
          pgbouncer_saturation_sli_query: { main: { pool => query } },
          pgbouncer_saturation_recovery_slo: { main: { pool => 0.9 } }
        }
      end

      it 'returns Unknown without querying' do
        expect(client).not_to receive(:query)

        expect(signal).to be_a(Gitlab::Database::HealthStatus::Signals::Unknown)
        expect(signal.reason).to include('SLO is not configured')
      end
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(sidekiq_throttling_pgbouncer_evaluator: false)
      end

      it 'returns NotAvailable without querying' do
        expect(client).not_to receive(:query)

        expect(signal).to be_a(Gitlab::Database::HealthStatus::Signals::NotAvailable)
      end
    end
  end

  describe '.configured_pools' do
    it 'returns the pools that have a query for the database' do
      expect(described_class.configured_pools(:main)).to contain_exactly(pool)
      expect(described_class.configured_pools(:ci)).to be_empty
    end

    context 'when a pool name has an unexpected format' do
      let(:settings) do
        { pgbouncer_saturation_sli_query: { main: { pool => query, "bad\npool" => query, 'Bad' => query } } }
      end

      it 'skips it' do
        expect(described_class.configured_pools(:main)).to contain_exactly(pool)
      end
    end

    context 'when no settings exist' do
      let(:settings) { nil }

      it 'returns no pools' do
        expect(described_class.configured_pools(:main)).to be_empty
      end
    end
  end

  describe '.client_configured?' do
    it 'is true for the Prometheus client with its URL' do
      expect(described_class.client_configured?).to be(true)
    end

    context 'without the Prometheus URL' do
      let(:settings) { { pgbouncer_saturation_sli_query: { main: { pool => query } } } }

      it 'is false' do
        expect(described_class.client_configured?).to be(false)
      end
    end

    context 'without settings' do
      let(:settings) { nil }

      it 'is false' do
        expect(described_class.client_configured?).to be(false)
      end
    end

    context 'when using the Mimir client' do
      before do
        stub_feature_flags(db_health_check_using_mimir_client: true)
      end

      where(:mimir_url, :user, :password, :configured) do
        'https://mimir' | 'user' | 'pass' | true
        nil             | 'user' | 'pass' | false
        'https://mimir' | nil    | 'pass' | false
        'https://mimir' | 'user' | ''     | false
      end

      with_them do
        let(:settings) { { mimir_api_url: mimir_url } }

        it 'requires the URL and both credentials' do
          stub_env('GITLAB_MIMIR_AUTH_USER', user)
          stub_env('GITLAB_MIMIR_AUTH_PASSWORD', password)

          expect(described_class.client_configured?).to be(configured)
        end
      end
    end
  end
end
