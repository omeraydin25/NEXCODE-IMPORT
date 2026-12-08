# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Database::PgAsh::ReportDocument, feature_category: :database do
  using RSpec::Parameterized::TableSyntax

  let(:connection) { ApplicationRecord.connection }
  let(:now) { Time.utc(2026, 10, 15, 9, 7, 30) }
  let(:from) { '2026-10-15T08:00:00Z' }
  let(:to) { '2026-10-15T09:05:00Z' }
  let(:window) { Time.utc(2026, 10, 15, 8, 0)..Time.utc(2026, 10, 15, 9, 5) }
  let(:busiest_minutes) { Time.utc(2026, 10, 15, 9, 1)..Time.utc(2026, 10, 15, 9, 3) }
  let(:with_query_text) { true }
  let(:vendored_version) { Gitlab::Database::PgAsh::VENDORED_VERSION }
  let(:installed_version) { vendored_version }
  let(:sampling_warning) { nil }
  let(:installer) do
    instance_double(Gitlab::Database::PgAsh::Installer,
      installed_version: installed_version, sampling_warning: sampling_warning)
  end

  let(:status) do
    {
      'version' => '2.0-beta1',
      'sample_interval' => 'PT1S',
      'last_sample_ts' => '2026-10-15 09:07:29+00',
      'missed_samples' => '2',
      'samples_total' => '3200'
    }
  end

  let(:coverage) { { from: '2026-10-15T08:00:00Z', to: '2026-10-15T09:05:00Z', source: 'rollup_1m' } }
  let(:wait_event_types) do
    [load_row(wait_event_type: 'Lock'), load_row(wait_event_type: 'CPU*'), load_row(wait_event_type: 'IO')]
  end

  let(:top_queries) { [query_row('42', 'SELECT $1'), query_row(nil, nil)] }
  let(:timelines) do
    {
      'Lock' => buckets(1.0, 4.0, 2.0, nil),
      'CPU*' => buckets(0.5, 1.0, 6.0, nil),
      'IO' => buckets(0.2, 0.0, nil, nil)
    }
  end

  let(:report) do
    instance_double(Gitlab::Database::PgAsh::Report,
      rollup_watermark: Time.utc(2026, 10, 15, 9, 6),
      status: status,
      query_text_available?: true,
      query_text_failed?: false,
      overview: { coverage: coverage, wait_event_types: wait_event_types, top_queries: top_queries },
      timelines: timelines)
  end

  subject(:document) do
    described_class.new(from: from, to: to, with_query_text: with_query_text, connection: connection, now: now).build
  end

  before do
    stub_application_setting(pg_ash_sampling_enabled: true)
    allow(Gitlab::Database::PgAsh::Installer).to receive(:new).with(connection).and_return(installer)
    allow(Gitlab::Database::PgAsh::Report).to receive(:new).and_return(report)
    allow(report).to receive(:queries).with(wait_event_type: 'CPU*').and_return([query_row('7', 'VACUUM t')])
    allow(report).to receive(:queries).with(wait_event_type: 'Lock').and_return([query_row('42', 'SELECT $1')])
  end

  def load_row(**attributes)
    { **attributes, avg_aas: 0.26, peak_aas: 5.67, p99_aas: 5.66, pct: 73.93 }
  end

  def query_row(query_id, query_text)
    load_row(query_id: query_id, query_text: query_text)
  end

  def buckets(*loads, step: 1.minute)
    loads.each_with_index.map do |load, index|
      { bucket_start: (Time.utc(2026, 10, 15, 9, 0) + (index * step)).iso8601, source: 'rollup_1m', avg_aas: load,
        peak_aas: load&.*(3), p99_aas: load&.*(2) }
    end
  end

  def have_read(window, **options)
    have_received(:new).with(window, connection, **options).at_least(:once)
  end

  describe 'what identifies the instance' do
    it 'comes first in every document' do
      expect(document.first(7).to_h).to eq(
        schema_version: 1,
        generated_at: '2026-10-15T09:07:30Z',
        gitlab_version: Gitlab::VERSION,
        postgresql_version: ApplicationRecord.database.version,
        pg_ash_version: vendored_version,
        supported_pg_ash_version: vendored_version,
        database: 'main'
      )
    end
  end

  context 'when pg_ash is not installed' do
    let(:installed_version) { nil }

    it 'says so and reads nothing', :aggregate_failures do
      expect(document).to include(installed: false, pg_ash_version: nil, message: 'pg_ash is not installed.')
      expect(document).not_to include(:supported, :window, :errors)
      expect(Gitlab::Database::PgAsh::Report).not_to have_received(:new)
    end
  end

  context 'when another pg_ash version is installed' do
    let(:installed_version) { '1.5' }

    it 'names both versions and reads nothing', :aggregate_failures do
      expect(document).to include(
        installed: true, supported: false, pg_ash_version: '1.5',
        supported_pg_ash_version: vendored_version,
        message: "pg_ash 1.5 is installed, but this version of GitLab reads pg_ash #{vendored_version}.")
      expect(document).not_to include(:window, :errors)
      expect(Gitlab::Database::PgAsh::Report).not_to have_received(:new)
    end
  end

  describe 'the time range' do
    it 'gives the range asked for in UTC, the range read and what pg_ash covered', :aggregate_failures do
      expect(document[:window]).to eq(
        requested: { from: '2026-10-15T08:00:00Z', to: '2026-10-15T09:05:00Z' },
        read: { from: '2026-10-15T08:00:00Z', to: '2026-10-15T09:05:00Z' },
        covered: coverage
      )
      expect(Gitlab::Database::PgAsh::Report).to have_read(window, with_query_text: true)
    end

    context 'with a time zone offset' do
      let(:from) { '2026-10-15T13:30:00+05:30' }
      let(:to) { '2026-10-15T14:35:00+05:30' }

      it 'reads the same minutes' do
        expect(document[:window]).to include(
          requested: { from: '2026-10-15T08:00:00Z', to: '2026-10-15T09:05:00Z' },
          read: { from: '2026-10-15T08:00:00Z', to: '2026-10-15T09:05:00Z' }
        )
      end
    end

    context 'without a time range' do
      let(:from) { nil }
      let(:to) { nil }

      it 'reads the 61 minutes that end at the newest minute rollup' do
        expect(document[:window]).to include(
          requested: nil, read: { from: '2026-10-15T08:05:00Z', to: '2026-10-15T09:06:00Z' })
      end

      context 'when pg_ash has no minute rollup yet' do
        before do
          allow(report).to receive(:rollup_watermark).and_return(nil)
        end

        it 'reads the 61 minutes that end a minute ago' do
          expect(document[:window]).to include(read: { from: '2026-10-15T08:05:00Z', to: '2026-10-15T09:06:00Z' })
        end
      end
    end

    context 'when the time range starts at or after the newest minute rollup' do
      let(:from) { '2026-10-15T09:06:20Z' }
      let(:to) { '2026-10-15T10:30:00Z' }

      it 'does not report the minutes before it instead', :aggregate_failures do
        expect { document }.to raise_error(
          described_class::NotSummarizedError, '2026-10-15T09:06:00Z')
        expect(report).not_to have_received(:overview)
      end
    end

    context 'when the time range starts a minute before the newest minute rollup' do
      let(:from) { '2026-10-15T09:05:00Z' }
      let(:to) { '2026-10-15T10:30:00Z' }

      it 'reads up to the rollup' do
        expect(document[:window]).to include(read: { from: '2026-10-15T08:05:00Z', to: '2026-10-15T09:06:00Z' })
      end
    end

    where(:case_name, :invalid_from, :invalid_to) do
      'a time without a time zone' | '2026-10-15T08:00:00'  | '2026-10-15T09:05:00Z'
      'only a start'               | '2026-10-15T08:00:00Z' | nil
      'only an end'                | nil                    | '2026-10-15T09:05:00Z'
      'an end before the start'    | '2026-10-15T09:05:00Z' | '2026-10-15T08:00:00Z'
      'more than 24 hours'         | '2026-10-14T08:00:00Z' | '2026-10-15T09:05:00Z'
    end

    with_them do
      let(:from) { invalid_from }
      let(:to) { invalid_to }

      it 'raises InvalidWindowError' do
        expect { document }.to raise_error(Gitlab::Database::PgAsh::Report::InvalidWindowError)
      end
    end
  end

  describe 'the load' do
    it 'holds the wait event types, top queries and limits of the Database diagnostics tab' do
      expect(document).to include(
        total_avg_aas: 0.78,
        wait_event_types: wait_event_types,
        top_queries: top_queries,
        limits: { wait_event_types: 20, queries: 10, busiest_period_wait_event_types: 3,
                  query_text_characters: 1_000, query_text_included: true }
      )
    end

    it 'puts what says how far to trust the data before the data, and the timeline last' do
      expect(document.keys.drop(9)).to eq(%i[
        window data_quality errors read_duration_s legend limits total_avg_aas wait_event_types top_queries
        busiest_period timeline
      ])
    end

    it 'explains its fields, with the number of busiest minutes it reads, and has no errors',
      :aggregate_failures do
      expect(document[:legend].keys).to include(:about, :values, :shares, :timeline, :caveats)
      expect(document[:legend][:busiest_period]).to start_with('The 2 consecutive minutes')
      expect(document[:errors]).to eq([])
    end
  end

  describe 'the timeline' do
    it 'puts the total and the load of the wait event types next to each other for each bucket with samples',
      :aggregate_failures do
      expect(document[:timeline]).to eq(
        source: 'rollup_1m',
        bucket_seconds: 60,
        buckets: 4,
        buckets_with_samples: 3,
        columns: ['bucket_start', 'total', 'Lock', 'CPU*', 'IO'],
        rows: [
          ['2026-10-15T09:00:00Z', 1.7, 1.0, 0.5, 0.2],
          ['2026-10-15T09:01:00Z', 5.0, 4.0, 1.0, 0.0],
          ['2026-10-15T09:02:00Z', 8.0, 2.0, 6.0, nil]
        ]
      )
      expect(document.keys.last).to eq(:timeline)
      expect(report).to have_received(:timelines).with(wait_event_types: ['Lock', 'CPU*', 'IO'])
    end

    context 'without load in the time range' do
      let(:wait_event_types) { [] }

      it 'reads no timeline', :aggregate_failures do
        expect(document).to include(timeline: nil, errors: [])
        expect(report).not_to have_received(:timelines)
      end
    end

    context 'when pg_ash read hourly summaries' do
      let(:wait_event_types) { [load_row(wait_event_type: 'Lock')] }
      let(:timelines) { { 'Lock' => buckets(1.0, 4.0, step: 1.hour) } }

      it 'has buckets of an hour' do
        expect(document[:timeline]).to include(bucket_seconds: 3_600, buckets: 2)
      end
    end

    context 'when a bucket has no samples' do
      let(:wait_event_types) { [load_row(wait_event_type: 'Lock')] }
      let(:timelines) { { 'Lock' => buckets(0.0, nil, 0.0) } }

      it 'lists only the buckets that have samples' do
        expect(document[:timeline]).to include(buckets: 3, buckets_with_samples: 2, rows: [
          ['2026-10-15T09:00:00Z', 0.0, 0.0], ['2026-10-15T09:02:00Z', 0.0, 0.0]
        ])
      end
    end

    context 'with a single bucket' do
      let(:wait_event_types) { [load_row(wait_event_type: 'Lock')] }
      let(:timelines) { { 'Lock' => buckets(4.0) } }

      it 'has no bucket width' do
        expect(document[:timeline]).to include(bucket_seconds: nil, buckets: 1)
      end
    end

    context 'when pg_ash returns no buckets' do
      let(:wait_event_types) { [load_row(wait_event_type: 'Lock')] }
      let(:timelines) { { 'Lock' => [] } }

      it 'has no source and no rows' do
        expect(document[:timeline]).to include(source: nil, buckets: 0, rows: [])
      end
    end
  end

  describe 'the busiest period' do
    it 'reads the queries of the two consecutive minutes with the most load, for the wait event types ' \
      'with load in those minutes, most load first', :aggregate_failures do
      expect(document[:busiest_period]).to eq(
        from: '2026-10-15T09:01:00Z',
        to: '2026-10-15T09:03:00Z',
        total_avg_aas: 6.5,
        queries_available: true,
        wait_event_types: [
          { wait_event_type: 'CPU*', queries: [query_row('7', 'VACUUM t')] },
          { wait_event_type: 'Lock', queries: [query_row('42', 'SELECT $1')] }
        ]
      )
      expect(Gitlab::Database::PgAsh::Report).to have_read(busiest_minutes, with_query_text: true)
      expect(report).not_to have_received(:queries).with(wait_event_type: 'IO')
    end

    context 'with more wait event types than it reads' do
      let(:wait_event_types) { %w[Lock CPU* IO Client].map { |type| load_row(wait_event_type: type) } }
      let(:timelines) do
        { 'Lock' => buckets(4.0, 2.0), 'CPU*' => buckets(1.0, 6.0), 'IO' => buckets(0.1, 0.1),
          'Client' => buckets(0.5, 0.5) }
      end

      before do
        allow(report).to receive(:queries).and_return([])
      end

      it 'reads the three with the most load' do
        expect(document[:busiest_period][:wait_event_types].pluck(:wait_event_type)).to eq(%w[CPU* Lock Client])
      end
    end

    context 'when two pairs of minutes have the same load' do
      let(:wait_event_types) { [load_row(wait_event_type: 'Lock')] }
      let(:timelines) { { 'Lock' => buckets(3.0, 3.0, 0.0, 3.0, 3.0) } }

      it 'reads the earlier pair' do
        expect(document[:busiest_period]).to include(from: '2026-10-15T09:00:00Z', to: '2026-10-15T09:02:00Z')
      end
    end

    context 'when the time range starts later than the range that pg_ash reads' do
      let(:from) { '2026-10-15T09:02:00Z' }
      let(:wait_event_types) { [load_row(wait_event_type: 'Lock')] }
      let(:timelines) { { 'Lock' => buckets(9.0, 9.0, 1.0, 2.0, 0.5) } }

      before do
        allow(report).to receive(:queries).and_return([])
      end

      it 'picks the busiest minutes of the time range that was asked for', :aggregate_failures do
        expect(document[:window]).to include(read: { from: '2026-10-15T08:04:00Z', to: '2026-10-15T09:05:00Z' })
        expect(document[:busiest_period]).to include(from: '2026-10-15T09:02:00Z', to: '2026-10-15T09:04:00Z')
      end
    end

    context 'when pg_ash no longer has the raw samples of those minutes' do
      before do
        allow(report).to receive(:queries).and_raise(Gitlab::Database::PgAsh::Report::QueryDetailsUnavailableError)
      end

      it 'says the queries are not available, without an error' do
        expect(document).to include(
          busiest_period: { from: '2026-10-15T09:01:00Z', to: '2026-10-15T09:03:00Z', total_avg_aas: 6.5,
                            queries_available: false, wait_event_types: [] },
          errors: []
        )
      end
    end

    context 'when pg_ash read hourly summaries' do
      let(:wait_event_types) { [load_row(wait_event_type: 'Lock')] }
      let(:timelines) { { 'Lock' => buckets(1.0, 4.0, step: 1.hour) } }

      it 'has no minutes to read' do
        expect(document[:busiest_period]).to be_nil
      end
    end

    context 'when no bucket has load' do
      let(:wait_event_types) { [load_row(wait_event_type: 'Lock')] }
      let(:timelines) { { 'Lock' => buckets(0.0, nil, 0.0) } }

      it 'reads no queries', :aggregate_failures do
        expect(document[:busiest_period]).to be_nil
        expect(report).not_to have_received(:queries)
      end
    end

    context 'with a single bucket' do
      let(:wait_event_types) { [load_row(wait_event_type: 'Lock')] }
      let(:timelines) { { 'Lock' => buckets(4.0) } }

      it 'has no consecutive minutes' do
        expect(document[:busiest_period]).to be_nil
      end
    end
  end

  describe 'data quality' do
    it 'gives the facts that limit the samples and a part of the pg_ash status' do
      expect(document[:data_quality]).to eq(
        sampling_enabled: true,
        all_sessions_sampled: true,
        query_text_available: true,
        pg_ash_status: { 'sample_interval' => 'PT1S', 'last_sample_ts' => '2026-10-15 09:07:29+00',
                         'missed_samples' => '2' },
        warnings: []
      )
    end

    context 'when sampling is turned off' do
      before do
        stub_application_setting(pg_ash_sampling_enabled: false)
      end

      it 'warns that nothing new is recorded' do
        expect(document[:data_quality]).to include(
          sampling_enabled: false, warnings: ['Sampling is turned off, so no new activity is recorded.'])
      end
    end

    context 'when the database user lacks the privileges of pg_read_all_stats' do
      let(:sampling_warning) { 'To sample every session, grant pg_read_all_stats' }

      it 'warns that only its own sessions are sampled' do
        expect(document[:data_quality]).to include(all_sessions_sampled: false, warnings: [
          'Only sessions of the GitLab database user are sampled, because it lacks the privileges of ' \
            'pg_read_all_stats.'
        ])
      end
    end

    context 'when pg_stat_statements is not installed' do
      before do
        allow(report).to receive(:query_text_available?).and_return(false)
      end

      it 'warns that there is no query text' do
        expect(document[:data_quality]).to include(query_text_available: false, warnings: [
          'Query text is not available, because pg_stat_statements is not installed.'
        ])
      end
    end

    context 'when the last sample is before the end of the time range' do
      let(:status) { { 'last_sample_ts' => '2026-10-15 09:04:59+00' } }

      it 'warns that the minutes after it have no samples' do
        expect(document[:data_quality][:warnings]).to eq([
          'The last sample is from 2026-10-15T09:04:59Z, before the end of the time range. ' \
            'The minutes after it have no samples.'
        ])
      end
    end

    context 'when the last sample is at the end of the time range' do
      let(:status) { { 'last_sample_ts' => '2026-10-15 09:05:00+00' } }

      it 'does not warn' do
        expect(document[:data_quality][:warnings]).to be_empty
      end
    end

    context 'when pg_ash has no samples' do
      let(:status) { { 'last_sample_ts' => 'no samples' } }

      it 'says so' do
        expect(document[:data_quality][:warnings]).to eq(['pg_ash has no samples.'])
      end
    end

    context 'when the pg_ash status has no last sample' do
      let(:status) { {} }

      it 'says that pg_ash has no samples' do
        expect(document[:data_quality][:warnings]).to eq(['pg_ash has no samples.'])
      end
    end

    context 'when the newest minute rollup is over 10 minutes before the requested end' do
      let(:to) { '2026-10-15T09:16:01Z' }
      let(:now) { Time.utc(2026, 10, 15, 9, 30) }

      it 'warns that the report ends at the rollup' do
        expect(document[:data_quality][:warnings]).to eq([
          'The newest minute summary of pg_ash is from 2026-10-15T09:06:00Z, so the report ends there ' \
            'and not at the requested end.'
        ])
      end
    end

    context 'when the requested end is in the future and the newest minute rollup is current' do
      let(:to) { '2026-10-15T12:00:00Z' }

      it 'does not blame the rollup' do
        expect(document[:data_quality][:warnings]).to be_empty
      end
    end

    context 'when the newest minute rollup is 10 minutes before the requested end' do
      let(:to) { '2026-10-15T09:16:00Z' }
      let(:now) { Time.utc(2026, 10, 15, 9, 30) }

      it 'does not warn' do
        expect(document[:data_quality][:warnings]).to be_empty
      end
    end

    context 'without a time range, when the newest minute rollup is over 10 minutes old' do
      let(:from) { nil }
      let(:to) { nil }
      let(:now) { Time.utc(2026, 10, 15, 9, 16, 1) }

      it 'warns that the report ends at the rollup' do
        expect(document[:data_quality][:warnings]).to include(a_string_starting_with(
          'The newest minute summary of pg_ash is from 2026-10-15T09:06:00Z'))
      end
    end
  end

  context 'when query text is left out' do
    let(:with_query_text) { false }

    it 'has no query text and does not read it', :aggregate_failures do
      expect(document[:limits]).to include(query_text_included: false)
      expect(document[:top_queries]).to eq([load_row(query_id: '42'), load_row(query_id: nil)])
      expect(document[:busiest_period][:wait_event_types].first[:queries]).to eq([load_row(query_id: '7')])
      expect(Gitlab::Database::PgAsh::Report).to have_read(window, with_query_text: false)
      expect(Gitlab::Database::PgAsh::Report).to have_read(busiest_minutes, with_query_text: false)
    end
  end

  describe 'how the sections are read' do
    it 'gives each section a report of its own, and with it the read budget of a request of the tab',
      :aggregate_failures do
      document

      expect(Gitlab::Database::PgAsh::Report).to have_received(:new)
        .with(nil, connection, with_query_text: true).twice
      expect(Gitlab::Database::PgAsh::Report).to have_received(:new)
        .with(window, connection, with_query_text: true).twice
      expect(Gitlab::Database::PgAsh::Report).to have_received(:new)
        .with(busiest_minutes, connection, with_query_text: true).once
    end

    it 'says how long each section took to read' do
      time = 100.0
      allow(Gitlab::Metrics::System).to receive(:monotonic_time) { time }
      allow(report).to receive(:overview) do
        time = 104.5
        { coverage: coverage, wait_event_types: wait_event_types, top_queries: top_queries }
      end

      expect(document[:read_duration_s]).to eq(
        window: 0.0, data_quality: 0.0, overview: 4.5, timeline: 0.0, busiest_period: 0.0)
    end
  end

  describe 'a section that cannot be read' do
    let(:timeout) { ActiveRecord::QueryCanceled.new('canceling statement due to statement timeout') }

    context 'when the overview fails' do
      before do
        allow(report).to receive(:overview).and_raise(timeout)
      end

      it 'is listed in errors with a generic message and tracked, and the sections that do not need it remain',
        :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(timeout, section: :overview)

        expect(document).to include(
          total_avg_aas: nil, wait_event_types: nil, top_queries: nil, timeline: nil, busiest_period: nil,
          errors: [
            { section: :overview, message: described_class::READ_FAILED },
            { section: :timeline, message: 'This section was not read, because overview could not be read.' },
            { section: :busiest_period, message: 'This section was not read, because timeline could not be read.' }
          ]
        )
        expect(document[:read_duration_s].keys).to eq(%i[window data_quality overview])
        expect(document[:window]).to include(read: { from: '2026-10-15T08:00:00Z', to: '2026-10-15T09:05:00Z' },
          covered: nil)
        expect(document[:data_quality]).to include(sampling_enabled: true)
        expect(document[:errors].first[:message]).not_to include('statement timeout')
      end
    end

    context 'when query text cannot be read' do
      before do
        allow(report).to receive(:query_text_failed?).and_return(true)
      end

      def text_error(section)
        message = "Query text could not be read for #{section}, so queries in it can be without text. " \
          'Run the report again.'

        { section: :query_text, message: message }
      end

      it 'keeps the load and the sections that need it, and lists the text as an error', :aggregate_failures do
        expect(document[:errors]).to eq([text_error('top_queries'), text_error('busiest_period')])
        expect(document).to include(wait_event_types: wait_event_types, top_queries: top_queries)
        expect(document[:timeline][:rows].size).to eq(3)
        expect(document[:busiest_period]).to include(queries_available: true)
      end
    end

    context 'when the busiest period fails' do
      before do
        allow(report).to receive(:queries).and_raise(timeout)
      end

      it 'keeps every other section', :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(timeout, section: :busiest_period)

        expect(document).to include(
          wait_event_types: wait_event_types, busiest_period: nil,
          errors: [{ section: :busiest_period, message: described_class::READ_FAILED }]
        )
        expect(document[:timeline][:rows].size).to eq(3)
      end
    end

    context 'when the queries behind the third of three wait event types cannot be read' do
      let(:wait_event_types) { %w[Lock CPU* IO Client].map { |type| load_row(wait_event_type: type) } }
      let(:timelines) do
        { 'Lock' => buckets(4.0, 2.0), 'CPU*' => buckets(1.0, 6.0), 'IO' => buckets(0.1, 0.1),
          'Client' => buckets(0.5, 0.5) }
      end

      before do
        allow(report).to receive(:queries).with(wait_event_type: 'Client').and_raise(timeout)
      end

      it 'keeps the first two, tracks the timeout and lists the third as an error', :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(timeout, section: :busiest_period)

        expect(document[:busiest_period]).to include(
          queries_available: true,
          wait_event_types: [
            { wait_event_type: 'CPU*', queries: [query_row('7', 'VACUUM t')] },
            { wait_event_type: 'Lock', queries: [query_row('42', 'SELECT $1')] }
          ]
        )
        expect(document[:errors]).to eq([{
          section: :busiest_period_queries,
          message: 'The queries behind Client could not be read. Run the report again.'
        }])
      end
    end

    context 'when pg_ash removes the raw samples after the first of three wait event types is read' do
      let(:wait_event_types) { %w[Lock CPU* IO Client].map { |type| load_row(wait_event_type: type) } }
      let(:timelines) do
        { 'Lock' => buckets(4.0, 2.0), 'CPU*' => buckets(1.0, 6.0), 'IO' => buckets(0.1, 0.1),
          'Client' => buckets(0.5, 0.5) }
      end

      before do
        allow(report).to receive(:queries).with(wait_event_type: 'Lock')
          .and_raise(Gitlab::Database::PgAsh::Report::QueryDetailsUnavailableError)
      end

      it 'keeps the first, does not read the third, and says the samples were removed', :aggregate_failures do
        expect(Gitlab::ErrorTracking).not_to receive(:track_exception)
        expect(report).not_to receive(:queries).with(wait_event_type: 'Client')

        expect(document[:busiest_period]).to include(
          queries_available: true,
          wait_event_types: [{ wait_event_type: 'CPU*', queries: [query_row('7', 'VACUUM t')] }]
        )
        expect(document[:errors]).to eq([{
          section: :busiest_period_queries,
          message: 'pg_ash removed the raw samples of the busiest minutes before the queries behind Lock, ' \
            'Client could be read.'
        }])
      end
    end

    context 'when data quality fails' do
      before do
        allow(report).to receive(:status).and_raise(timeout)
      end

      it 'keeps the load', :aggregate_failures do
        expect(document).to include(
          data_quality: nil, wait_event_types: wait_event_types,
          errors: [{ section: :data_quality, message: described_class::READ_FAILED }]
        )
      end
    end

    context 'when the newest rollup cannot be read' do
      before do
        allow(report).to receive(:rollup_watermark).and_raise(timeout)
      end

      it 'reads nothing else and still identifies the instance', :aggregate_failures do
        expect(document).to include(
          installed: true, supported: true, window: nil, data_quality: nil, wait_event_types: nil, timeline: nil
        )
        expect(document[:errors].pluck(:section)).to eq(%i[window data_quality overview timeline busiest_period])
        expect(document[:errors].first).to eq(section: :window, message: described_class::READ_FAILED)
        expect(document[:errors].second[:message]).to eq(
          'This section was not read, because window could not be read.')
        expect(report).not_to have_received(:overview)
        expect(report).not_to have_received(:status)
      end
    end
  end
end
