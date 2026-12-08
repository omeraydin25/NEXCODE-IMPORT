# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Geo::HealthCheck::Streaming, feature_category: :geo_replication do
  using RSpec::Parameterized::TableSyntax

  subject(:streaming) { described_class.new }

  describe '#problems' do
    context 'with streaming replication that is not working' do
      it 'reports that the node is not replicating' do
        allow(ActiveRecord::Base).to receive_message_chain('connection.execute').with(no_args)
          .with('SELECT * FROM pg_last_wal_receive_lsn() as result').and_return([{ 'result' => 'fake' }])
        allow(ActiveRecord::Base).to receive_message_chain('connection.select_values').with(no_args)
          .with('SELECT pid FROM pg_stat_wal_receiver').and_return([])

        expect(streaming.problems).to eq([described_class::NOT_REPLICATING_MESSAGE])
      end
    end

    context 'with archive recovery (no WAL receive LSN)' do
      where(:replay_timestamp, :replicating) do
        nil    | false
        'fake' | true
      end

      with_them do
        before do
          allow(ActiveRecord::Base).to receive_message_chain('connection.execute').with(no_args)
            .with('SELECT * FROM pg_last_wal_receive_lsn() as result').and_return([{ 'result' => nil }])
          allow(ActiveRecord::Base).to receive_message_chain('connection.execute').with(no_args)
            .with('SELECT * FROM pg_last_xact_replay_timestamp() as result')
            .and_return([{ 'result' => replay_timestamp }])
        end

        it 'is never enabled without working, so it reports no problem', :aggregate_failures do
          expect(streaming.enabled?).to eq(replicating)
          expect(streaming.working?).to eq(replicating)
          expect(streaming.problems).to be_empty
        end
      end
    end

    where(:enabled, :working, :result) do
      false | false | []
      true  | true  | []
      true  | false | [described_class::NOT_REPLICATING_MESSAGE]
    end

    with_them do
      it 'reports a problem only when replication is enabled but not working' do
        allow(streaming).to receive_messages(enabled?: enabled, working?: working)

        expect(streaming.problems).to eq(result)
      end
    end
  end

  describe '#lag_seconds' do
    let(:query) do
      'SELECT CASE WHEN pg_last_wal_receive_lsn() = pg_last_wal_replay_lsn() THEN 0 ' \
        'ELSE EXTRACT (EPOCH FROM now() - pg_last_xact_replay_timestamp())::INTEGER END AS replication_lag'
    end

    before do
      allow(streaming).to receive(:enabled?).and_return(replication_enabled)
      allow(ActiveRecord::Base).to receive_message_chain('connection.execute').with(query)
        .and_return([{ 'replication_lag' => lag_in_seconds }])
    end

    context 'when replication is not enabled' do
      let(:replication_enabled) { false }
      let(:lag_in_seconds) { nil }

      it 'returns nil' do
        expect(streaming.lag_seconds).to be_nil
      end
    end

    context 'when there is no lag' do
      let(:replication_enabled) { true }
      let(:lag_in_seconds) { nil }

      it 'returns 0 seconds' do
        expect(streaming.lag_seconds).to eq(0)
      end
    end

    context 'when there is lag' do
      let(:replication_enabled) { true }
      let(:lag_in_seconds) { 7 }

      it 'returns the number of seconds' do
        expect(streaming.lag_seconds).to eq(7)
      end
    end

    context 'when the lag query fails' do
      let(:replication_enabled) { true }
      let(:lag_in_seconds) { nil }

      it 'propagates the error' do
        allow(ApplicationRecord).to receive_message_chain(:connection, :execute)
          .and_raise(ActiveRecord::StatementInvalid)

        expect { streaming.lag_seconds }.to raise_error(ActiveRecord::StatementInvalid)
      end
    end
  end

  describe '#enabled?' do
    where(:streaming_replication_enabled, :archive_recovery_replication_enabled, :result) do
      false | false | false
      true  | false | true
      false | true  | true
    end

    with_them do
      before do
        allow(streaming).to receive_messages(
          streaming_replication_enabled?: streaming_replication_enabled,
          archive_recovery_replication_enabled?: archive_recovery_replication_enabled
        )
      end

      it 'returns the correct result' do
        expect(streaming.enabled?).to eq(result)
      end
    end
  end

  describe '#working?' do
    where(:streaming_replication_enabled, :streaming_replication_active, :some_replication_active, :result) do
      false | nil   | false | false
      false | nil   | true  | true
      true  | false | nil   | false
      true  | true  | nil   | true
    end

    with_them do
      before do
        allow(streaming).to receive_messages(
          streaming_replication_enabled?: streaming_replication_enabled,
          streaming_replication_active?: streaming_replication_active,
          some_replication_active?: some_replication_active
        )
      end

      it 'returns the correct result' do
        expect(streaming.working?).to eq(result)
      end
    end
  end

  describe '#fix_hints' do
    it { expect(streaming.fix_hints).to eq([described_class::SETUP_HINT]) }
  end

  describe '#help_page_url' do
    it { expect(streaming.help_page_url).to end_with('/help/administration/geo/setup/database.md') }
  end

  describe '#status_fields' do
    it { expect(streaming.status_fields).to eq({}) }
  end
end
