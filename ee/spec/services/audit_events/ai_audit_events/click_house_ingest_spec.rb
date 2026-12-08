# frozen_string_literal: true

require 'spec_helper'

RSpec.describe AuditEvents::AiAuditEvents::ClickHouseIngest, :clean_gitlab_redis_rate_limiting,
  feature_category: :audit_events do
  let(:audit_events) { [instance_double(::AuditEvents::AiAuditEvent)] }
  let(:histogram) { instance_double(Prometheus::Client::Histogram, observe: nil) }
  let(:volume_threshold) { described_class::CIRCUIT_OPTIONS[:volume_threshold] }

  before do
    allow(Gitlab::Metrics).to receive(:histogram).and_call_original
    allow(Gitlab::Metrics).to receive(:histogram)
      .with(:gitlab_ai_audit_events_clickhouse_insert_duration_seconds, anything, anything, anything)
      .and_return(histogram)
  end

  # @note Frozen, so the failures land in one Circuitbox time bucket even across a minute boundary.
  def fail_inserts(count, error = ClickHouse::Client::DatabaseError.new('insert failed'))
    allow(::AuditEvents::AiAuditEvent).to receive(:bulk_store_to_clickhouse).and_raise(error)

    freeze_time do
      count.times do
        expect { described_class.insert(audit_events) }.to raise_error(error.class)
      end
    end
  end

  describe '.insert' do
    it 'inserts through the model and returns the row count' do
      expect(::AuditEvents::AiAuditEvent).to receive(:bulk_store_to_clickhouse).with(audit_events).and_return(2)

      expect(described_class.insert(audit_events)).to eq(2)
    end

    it 'observes the insert duration with result: :success' do
      allow(::AuditEvents::AiAuditEvent).to receive(:bulk_store_to_clickhouse).and_return(1)

      expect(histogram).to receive(:observe).with({ result: :success }, a_value >= 0)

      described_class.insert(audit_events)
    end

    it 're-raises the ClickHouse error itself and observes result: :error' do
      allow(::AuditEvents::AiAuditEvent).to receive(:bulk_store_to_clickhouse)
        .and_raise(ClickHouse::Client::DatabaseError, 'insert failed')

      expect(histogram).to receive(:observe).with({ result: :error }, a_value >= 0)

      expect { described_class.insert(audit_events) }
        .to raise_error(ClickHouse::Client::DatabaseError, 'insert failed')
    end

    it 'counts HTTP errors as ClickHouse failures' do
      fail_inserts(volume_threshold, Net::ReadTimeout.new)

      expect(described_class.available?).to be(false)
    end

    it 'neither counts nor records errors the circuit does not track', :aggregate_failures do
      expect(histogram).not_to receive(:observe)

      fail_inserts(volume_threshold, ArgumentError.new('bad row'))

      expect(described_class.available?).to be(true)
    end

    context 'when the circuit is open' do
      before do
        fail_inserts(volume_threshold)
      end

      it 'raises OpenCircuitError without calling ClickHouse and observes result: :circuit_open',
        :aggregate_failures do
        expect(::AuditEvents::AiAuditEvent).not_to receive(:bulk_store_to_clickhouse)
        expect(histogram).to receive(:observe).with({ result: :circuit_open }, a_value >= 0)

        expect { described_class.insert(audit_events) }.to raise_error(Circuitbox::OpenCircuitError)
      end
    end

    describe 'insert slots' do
      def slots_in_use
        Gitlab::Redis::RateLimiting.with { |redis| redis.zcard(described_class::SLOTS_KEY) }
      end

      def take_slots(count, at: Time.current.to_f)
        Gitlab::Redis::RateLimiting.with do |redis|
          count.times { |i| redis.zadd(described_class::SLOTS_KEY, at, "holder-#{i}") }
        end
      end

      it 'holds a slot during the insert and releases it after', :aggregate_failures do
        in_use_during_insert = nil
        allow(::AuditEvents::AiAuditEvent).to receive(:bulk_store_to_clickhouse) do
          in_use_during_insert = slots_in_use
          1
        end

        described_class.insert(audit_events)

        expect(in_use_during_insert).to eq(1)
        expect(slots_in_use).to eq(0)
      end

      it 'releases its slot when the insert raises', :aggregate_failures do
        allow(::AuditEvents::AiAuditEvent).to receive(:bulk_store_to_clickhouse)
          .and_raise(ClickHouse::Client::DatabaseError, 'insert failed')

        expect { described_class.insert(audit_events) }.to raise_error(ClickHouse::Client::DatabaseError)
        expect(slots_in_use).to eq(0)
      end

      it 'takes over the slots of holders that died' do
        take_slots(described_class::MAX_CONCURRENT_INSERTS, at: Time.current.to_f - described_class::SLOT_TTL - 1)
        allow(::AuditEvents::AiAuditEvent).to receive(:bulk_store_to_clickhouse).and_return(1)

        expect(described_class.insert(audit_events)).to eq(1)
      end

      it 'lets the insert through when the rate-limiting Redis fails' do
        allow(Gitlab::Redis::RateLimiting).to receive(:with_suppressed_errors).and_return(nil)
        allow(::AuditEvents::AiAuditEvent).to receive(:bulk_store_to_clickhouse).and_return(1)

        expect(described_class.insert(audit_events)).to eq(1)
      end

      context 'when every slot is taken' do
        before do
          take_slots(described_class::MAX_CONCURRENT_INSERTS)
          allow(described_class).to receive(:sleep)
        end

        it 'waits, then raises ThrottledError without calling ClickHouse and observes result: :throttled',
          :aggregate_failures do
          expect(::AuditEvents::AiAuditEvent).not_to receive(:bulk_store_to_clickhouse)
          expect(histogram).to receive(:observe).with({ result: :throttled }, a_value >= 0)

          expect { described_class.insert(audit_events) }.to raise_error(described_class::ThrottledError)
          expect(described_class).to have_received(:sleep)
            .with(described_class::SLOT_RETRY_DELAY).exactly(described_class::SLOT_ATTEMPTS - 1).times
        end

        it 'inserts once a slot frees up while it waits' do
          allow(described_class).to receive(:sleep) do
            Gitlab::Redis::RateLimiting.with { |redis| redis.zrem(described_class::SLOTS_KEY, 'holder-0') }
          end
          allow(::AuditEvents::AiAuditEvent).to receive(:bulk_store_to_clickhouse).and_return(1)

          expect(described_class.insert(audit_events)).to eq(1)
        end

        it 'does not count throttled inserts against the circuit', :aggregate_failures do
          freeze_time do
            volume_threshold.times do
              expect { described_class.insert(audit_events) }.to raise_error(described_class::ThrottledError)
            end
          end

          expect(described_class.available?).to be(true)
        end
      end

      context 'when the circuit is open and every slot is taken' do
        before do
          fail_inserts(volume_threshold)
          take_slots(described_class::MAX_CONCURRENT_INSERTS)
          allow(described_class).to receive(:sleep)
        end

        it 'raises OpenCircuitError without waiting for a slot and observes result: :circuit_open',
          :aggregate_failures do
          expect(histogram).to receive(:observe).with({ result: :circuit_open }, a_value >= 0)

          expect { described_class.insert(audit_events) }.to raise_error(Circuitbox::OpenCircuitError)
          expect(described_class).not_to have_received(:sleep)
        end
      end
    end
  end

  describe '.available?' do
    it 'is true while the circuit is closed' do
      expect(described_class.available?).to be(true)
    end

    it 'stays true below the volume threshold' do
      fail_inserts(volume_threshold - 1)

      expect(described_class.available?).to be(true)
    end

    it 'is false once enough inserts fail, until the sleep window passes', :aggregate_failures do
      fail_inserts(volume_threshold)

      expect(described_class.available?).to be(false)

      ttl = Gitlab::Redis::RateLimiting.with { |redis| redis.ttl("circuits:#{described_class::CIRCUIT_NAME}:open") }
      expect(ttl).to be_between(1, described_class::CIRCUIT_OPTIONS[:sleep_window])
    end
  end
end
