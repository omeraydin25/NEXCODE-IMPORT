# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Gitlab::Database::PgAsh::ReportPrinter, feature_category: :database do
  let(:io) { StringIO.new }
  let(:long_query) { "SELECT #{'a, ' * 40}b FROM t" }
  let(:document) do
    {
      generated_at: '2026-10-15T09:07:30Z',
      gitlab_version: '19.7.0',
      postgresql_version: '17.8',
      pg_ash_version: '2.0-beta1',
      supported_pg_ash_version: '2.0-beta1',
      database: 'main',
      installed: true,
      supported: true,
      window: {
        requested: { from: '2026-10-15T08:04:00Z', to: '2026-10-15T09:05:00Z' },
        read: { from: '2026-10-15T08:04:00Z', to: '2026-10-15T09:05:00Z' },
        covered: { from: '2026-10-15T08:04:00Z', to: '2026-10-15T09:05:00Z', source: 'rollup_1m' }
      },
      data_quality: {
        sampling_enabled: true,
        all_sessions_sampled: false,
        query_text_available: true,
        pg_ash_status: { 'sample_interval' => 'PT1S', 'missed_samples' => '2' },
        warnings: ['Only sessions of the GitLab database user are sampled.']
      },
      wait_event_types: [
        { wait_event_type: 'Lock', avg_aas: 3.82, peak_aas: 11.92, p99_aas: 11.9, pct: 73.81 },
        { wait_event_type: 'CPU*', avg_aas: 0.4, peak_aas: nil, p99_aas: nil, pct: 26.19 }
      ],
      top_queries: [
        { query_id: nil, query_text: nil, avg_aas: 3.34, peak_aas: 10.5, p99_aas: 10.48, pct: 64.61 },
        { query_id: '42', query_text: long_query, avg_aas: 0.59, peak_aas: 1.83, p99_aas: 1.83, pct: 11.39 },
        { query_id: '-7', query_text: nil, avg_aas: 0.35, peak_aas: 1.33, p99_aas: 1.31, pct: 6.74 }
      ],
      timeline: {
        source: 'rollup_1m',
        bucket_seconds: 60,
        buckets: 4,
        buckets_with_samples: 3,
        columns: ['bucket_start', 'total', 'Lock', 'CPU*'],
        rows: [
          ['2026-10-15T09:00:00Z', 1.5, 1.0, 0.5],
          ['2026-10-15T09:01:00Z', 5.0, 4.0, 1.0],
          ['2026-10-15T09:03:00Z', 0.0, 0.0, nil]
        ]
      },
      busiest_period: {
        from: '2026-10-15T09:00:00Z',
        to: '2026-10-15T09:02:00Z',
        total_avg_aas: 3.25,
        queries_available: true,
        wait_event_types: [
          { wait_event_type: 'Lock', queries: [
            { query_id: '42', query_text: 'SELECT $1', avg_aas: 2.5, peak_aas: 4.0, p99_aas: 4.0, pct: 100.0 }
          ] },
          { wait_event_type: 'CPU*', queries: [] }
        ]
      },
      read_duration_s: { window: 0.004, data_quality: 0.01, overview: 0.2, timeline: 0.006, busiest_period: 0.5 },
      errors: []
    }
  end

  subject(:output) do
    described_class.new(document, io).print
    io.string
  end

  it 'prints the whole document as text' do
    expect(output).to eq(<<~TEXT)
      Active session history report
      Generated at 2026-10-15T09:07:30Z
      GitLab 19.7.0, PostgreSQL 17.8, pg_ash 2.0-beta1, main database

      Time range (UTC)
        Requested  2026-10-15T08:04:00Z to 2026-10-15T09:05:00Z
        Read       2026-10-15T08:04:00Z to 2026-10-15T09:05:00Z
        Covered    2026-10-15T08:04:00Z to 2026-10-15T09:05:00Z from rollup_1m

      Data quality (when the report was created)
        Sampling turned on    yes
        All sessions sampled  no
        Query text available  yes
        sample_interval       PT1S
        missed_samples        2
        Warning: Only sessions of the GitLab database user are sampled.

      Load by wait event type (average active sessions)
        Wait event type  Average  Peak   p99    Share
        ---------------  -------  -----  -----  ------
        Lock             3.82     11.92  11.90  73.81%
        CPU*             0.40     -      -      26.19%

      Top queries
        Query ID        Average  Peak   p99    Share   Query
        --------------  -------  -----  -----  ------  --------------------------------------------------------------------------------
        42              0.59     1.83   1.83   11.39%  SELECT a, a, a, a, a, a, a, a, a, a, a, a, a, a, a, a, a, a, a, a, a, a, a, a...
        -7              0.35     1.33   1.31   6.74%   not available
        not attributed  3.34     10.50  10.48  64.61%

      Timeline (average active sessions)
        Start (UTC)           Total  Lock  CPU*
        --------------------  -----  ----  ----
        2026-10-15T09:00:00Z  1.50   1.00  0.50
        2026-10-15T09:01:00Z  5.00   4.00  1.00
        2026-10-15T09:03:00Z  0.00   0.00  -
        3 of 4 minutes have samples. The others are not listed.

      Queries in the busiest minutes
        2026-10-15T09:00:00Z to 2026-10-15T09:02:00Z (UTC), 3.25 average active sessions
        Lock
          Query ID  Average  Peak  p99   Share    Query
          --------  -------  ----  ----  -------  ---------
          42        2.50     4.00  4.00  100.00%  SELECT $1
        CPU*
          No load.

      Notes
        - Load is in average active sessions: the average number of sessions that were running or waiting at
          the same time.
        - Share is the share of the load in the covered period. In Queries in the busiest minutes, it is the
          share of the load of that wait event type in those minutes.
        - "not attributed" is load that pg_ash could not attribute to a query, such as queries that wait for a
          table lock. In Top queries, it is also the load of queries that were not among the top queries of a
          minute.
        - A query is "not available" when pg_stat_statements has no text for it, when its statement type is
          not shown, or when Errors lists query_text.
        - A minute without samples counts as no load, so no load does not prove that the database was idle.
        - Only the main database on the primary is covered. Load on read replicas is not included.

      Read from the database in 0.72 seconds
    TEXT
  end

  context 'when pg_ash is not installed' do
    let(:document) { { installed: false, message: 'pg_ash is not installed.' } }

    it 'prints only the message' do
      expect(output).to eq("pg_ash is not installed.\n")
    end
  end

  context 'when another pg_ash version is installed' do
    let(:document) { { installed: true, supported: false, message: 'pg_ash 1.5 is installed.' } }

    it 'prints only the message' do
      expect(output).to eq("pg_ash 1.5 is installed.\n")
    end
  end

  context 'without a requested time range and without data' do
    before do
      document[:window] = { requested: nil, read: document.dig(:window, :read), covered: nil }
      document.merge!(wait_event_types: [], top_queries: [], timeline: nil, busiest_period: nil)
    end

    it 'says so in each section', :aggregate_failures do
      expect(output).to include("  Requested  last hour\n", "  Covered    no data\n")
      expect(output).to include("Load by wait event type (average active sessions)\n  No load.\n")
      expect(output).to include("Top queries\n  No load.\n")
      expect(output).to include("(average active sessions)\n  No load.\n\nQueries in the busiest minutes")
      expect(output).to include(
        "Queries in the busiest minutes\n  The requested time range has no load, or is shorter than 2 minutes.\n")
    end
  end

  context 'when the timeline has no rows' do
    before do
      document[:timeline][:rows] = []
    end

    it 'says that there is no load' do
      expect(output).to include("Timeline (average active sessions)\n  No load.\n")
    end
  end

  context 'with a time range a minute longer than the timeline has rows' do
    before do
      document[:window][:read] = { from: '2026-10-15T08:03:00Z', to: '2026-10-15T09:05:00Z' }
    end

    it 'puts two minutes in a row, from the start of the range, with their average and busiest minute' do
      expect(output).to include(<<~TEXT.indent(2))
        Each row is the average of up to 2 minutes, and Peak is its busiest minute. To get every minute that has samples, use FORMAT=json.
        Start (UTC)           Average  Peak  Lock  CPU*
        --------------------  -------  ----  ----  ----
        2026-10-15T08:59:00Z  0.75     1.50  0.50  0.25
        2026-10-15T09:01:00Z  2.50     5.00  2.00  0.50
        2026-10-15T09:03:00Z  0.00     0.00  0.00  0.00
        3 of 4 minutes have samples. The others are not listed.
      TEXT
    end
  end

  context 'with a time range that its rows do not divide evenly' do
    before do
      document[:window][:read] = { from: '2026-10-15T08:02:00Z', to: '2026-10-15T09:05:00Z' }
      document[:timeline][:rows] << ['2026-10-15T09:04:00Z', 3.0, 2.0, 1.0]
    end

    it 'divides the last row by the minutes it has in the time range' do
      expect(output).to include(<<~TEXT.indent(2))
        2026-10-15T09:00:00Z  3.25     5.00  2.50  0.75
        2026-10-15T09:02:00Z  0.00     0.00  0.00  0.00
        2026-10-15T09:04:00Z  3.00     3.00  2.00  1.00
      TEXT
    end
  end

  context 'with a time range of 24 hours' do
    before do
      document[:window][:read] = { from: '2026-10-14T09:05:00Z', to: '2026-10-15T09:05:00Z' }
    end

    it 'puts 24 minutes in a row' do
      expect(output).to include(
        "  Each row is the average of up to 24 minutes, and Peak is its busiest minute.",
        "  2026-10-15T08:41:00Z  0.27     5.00  0.21  0.06\n")
    end
  end

  context 'when pg_ash read hourly summaries' do
    before do
      document[:window][:read] = { from: '2026-10-15T07:00:00Z', to: '2026-10-15T10:00:00Z' }
      document[:timeline].merge!(bucket_seconds: 3_600, buckets: 3, buckets_with_samples: 2, rows: [
        ['2026-10-15T07:00:00Z', 1.5, 1.0, 0.5], ['2026-10-15T08:00:00Z', 5.0, 4.0, 1.0]
      ])
      document[:wait_event_types] = [{ wait_event_type: 'Lock', avg_aas: 3.82, peak_aas: nil, p99_aas: nil, pct: nil }]
      document[:busiest_period] = nil
    end

    it 'prints a dash for a value that pg_ash did not return' do
      expect(output).to include("  Lock             3.82     -     -    -\n")
    end

    it 'lists the hours as they are', :aggregate_failures do
      expect(output).to include(<<~TEXT.indent(2))
        Start (UTC)           Total  Lock  CPU*
        --------------------  -----  ----  ----
        2026-10-15T07:00:00Z  1.50   1.00  0.50
        2026-10-15T08:00:00Z  5.00   4.00  1.00
        2 of 3 hours have samples. The others are not listed.
      TEXT
      expect(output).not_to include('Each row is the average')
    end

    it 'says why there are no busiest minutes' do
      expect(output).to include(
        "Queries in the busiest minutes\n  pg_ash read hourly summaries for the time range, which have no minutes.\n")
    end
  end

  context 'when pg_ash no longer has the raw samples of the busiest minutes' do
    before do
      document[:busiest_period] = { from: '2026-10-15T09:00:00Z', to: '2026-10-15T09:02:00Z', total_avg_aas: 3.25,
                                    queries_available: false, wait_event_types: [] }
    end

    it 'says so' do
      expect(output).to include(
        "  2026-10-15T09:00:00Z to 2026-10-15T09:02:00Z (UTC), 3.25 average active sessions\n  " \
          "pg_ash no longer has the raw samples of these minutes.\n")
    end
  end

  context 'when query text has line breaks and control characters' do
    before do
      document[:top_queries] = [
        { query_id: '42', query_text: "SELECT a,\n       b\tFROM \"t\e[31m\"\r\n WHERE c = $1", avg_aas: 0.59,
          peak_aas: 1.83, p99_aas: 1.83, pct: 11.39 }
      ]
    end

    it 'prints it on one line without them' do
      expect(output).to include(%(  42        0.59     1.83  1.83  11.39%  SELECT a, b FROM "t [31m" WHERE c = $1\n))
    end
  end

  context 'when a quoted name in query text has Unicode format characters' do
    before do
      document[:top_queries] = [
        { query_id: '42', query_text: %(SELECT 1 FROM "a\u202Eb\u200Bc\uFEFFd"), avg_aas: 0.59, peak_aas: 1.83,
          p99_aas: 1.83, pct: 11.39 }
      ]
    end

    it 'prints a space in their place, so they cannot reorder or hide text' do
      expect(output).to include(%(  42        0.59     1.83  1.83  11.39%  SELECT 1 FROM "a b c d"\n))
    end
  end

  context 'when query text was left out' do
    before do
      document[:top_queries] = [{ query_id: '42', avg_aas: 0.59, peak_aas: 1.83, p99_aas: 1.83, pct: 11.39 }]
      document[:busiest_period][:wait_event_types].first[:queries].first.delete(:query_text)
    end

    it 'has no query column, and says so once', :aggregate_failures do
      expect(output).to include(<<~TEXT.indent(2))
        Query ID  Average  Peak  p99   Share
        --------  -------  ----  ----  ------
        42        0.59     1.83  1.83  11.39%
        Query text was left out of this report.
      TEXT
      expect(output).to include("    42        2.50     4.00  4.00  100.00%\n  CPU*\n")
    end
  end

  context 'when the load could not be read' do
    before do
      document[:window][:covered] = nil
      document.merge!(
        wait_event_types: nil, top_queries: nil, timeline: nil, busiest_period: nil,
        errors: [
          { section: :overview, message: 'This section could not be read.' },
          { section: :timeline, message: 'This section was not read, because overview could not be read.' },
          { section: :busiest_period, message: 'This section was not read, because timeline could not be read.' }
        ]
      )
    end

    it 'does not say that the time range has no data or no load', :aggregate_failures do
      expect(output).to include("  Covered    not available\n")
      expect(output).not_to include('No load.', 'no data', 'has no load')
      expect(output.scan("  Not available.\n").size).to eq(4)
    end
  end

  context 'when sections could not be read' do
    before do
      document.merge!(
        window: nil, data_quality: nil, wait_event_types: nil, top_queries: nil, timeline: nil, busiest_period: nil,
        errors: [
          { section: :timeline, message: 'This section could not be read.' },
          { section: :busiest_period, message: 'This section could not be read.' }
        ]
      )
    end

    it 'marks them as not available and lists the errors', :aggregate_failures do
      expect(output.scan("  Not available.\n").size).to eq(6)
      expect(output).to include(
        "Errors\n  timeline: This section could not be read.\n  busiest_period: This section could not be read.\n")
    end
  end
end
