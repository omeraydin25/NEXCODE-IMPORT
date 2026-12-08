# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Database::PgAsh::ReportTask, feature_category: :database do
  using RSpec::Parameterized::TableSyntax

  let(:io) { StringIO.new }
  let(:env) { {} }
  let(:document) { { schema_version: 1, installed: true, supported: true, errors: [] } }
  let(:report_document) { instance_double(Gitlab::Database::PgAsh::ReportDocument, build: document) }
  let(:printer) { instance_double(Gitlab::Database::PgAsh::ReportPrinter, print: nil) }

  subject(:run) { described_class.new(env, io).run }

  before do
    allow(Gitlab::Database::PgAsh::ReportDocument).to receive(:new).and_return(report_document)
    allow(Gitlab::Database::PgAsh::ReportPrinter).to receive(:new).with(document, io).and_return(printer)
  end

  context 'without parameters' do
    it 'prints the last hour as text, with query text', :aggregate_failures do
      expect(run).to be(true)

      expect(Gitlab::Database::PgAsh::ReportDocument).to have_received(:new)
        .with(from: nil, to: nil, with_query_text: true)
      expect(printer).to have_received(:print)
      expect(io.string).to be_empty
    end
  end

  describe 'FORMAT' do
    context 'with json, in any case' do
      where(:value) { ['json', 'JSON', ' Json '] }

      with_them do
        let(:env) { { 'FORMAT' => value } }

        it 'prints nothing but the JSON document', :aggregate_failures do
          run

          expect(io.string).to eq(<<~JSON)
            {
              "schema_version": 1,
              "installed": true,
              "supported": true,
              "errors": []
            }
          JSON
          expect(printer).not_to have_received(:print)
        end
      end
    end

    context 'with a timeline' do
      let(:env) { { 'FORMAT' => 'json' } }
      let(:document) do
        {
          top_queries: [{ query_text: 'timeline rows' }],
          errors: [],
          timeline: { columns: %w[bucket_start total Lock], rows: [['2026-10-15T09:00:00Z', 1.5, nil],
            ['2026-10-15T09:01:00Z', 5.0, 4.0]] }
        }
      end

      it 'prints each row on one line, and leaves the same words in a query alone' do
        run

        expect(io.string).to eq(<<~JSON)
          {
            "top_queries": [
              {
                "query_text": "timeline rows"
              }
            ],
            "errors": [],
            "timeline": {
              "columns": [
                "bucket_start",
                "total",
                "Lock"
              ],
              "rows": [
                ["2026-10-15T09:00:00Z",1.5,null],
                ["2026-10-15T09:01:00Z",5.0,4.0]
              ]
            }
          }
        JSON
      end
    end

    context 'with a timeline that has no rows' do
      let(:env) { { 'FORMAT' => 'json' } }
      let(:document) { { errors: [], timeline: { rows: [] } } }

      it 'prints an empty list' do
        run

        expect(io.string).to eq(<<~JSON)
          {
            "errors": [],
            "timeline": {
              "rows": []
            }
          }
        JSON
      end
    end

    context 'with text, in any case, or without a value' do
      where(:value) { ['text', 'TEXT', '', '  '] }

      with_them do
        let(:env) { { 'FORMAT' => value } }

        it 'prints text' do
          run

          expect(printer).to have_received(:print)
        end
      end
    end

    context 'with another format' do
      let(:env) { { 'FORMAT' => 'xml' } }

      it 'names the valid formats and the value, and reads nothing', :aggregate_failures do
        expect { run }.to raise_error(
          described_class::InvalidParameterError, 'FORMAT must be one of text, json, got: "xml"')
        expect(Gitlab::Database::PgAsh::ReportDocument).not_to have_received(:new)
      end
    end
  end

  describe 'QUERY_TEXT' do
    where(:value, :with_query_text) do
      'false' | false
      '0'     | false
      'true'  | true
      ' 1 '   | true
      ''      | true
    end

    with_them do
      let(:env) { { 'QUERY_TEXT' => value } }

      it 'decides whether the report has query text' do
        run

        expect(Gitlab::Database::PgAsh::ReportDocument).to have_received(:new)
          .with(from: nil, to: nil, with_query_text: with_query_text)
      end
    end

    context 'with a value that is not a boolean' do
      let(:env) { { 'QUERY_TEXT' => 'flase' } }

      it 'does not fall back to a report with query text', :aggregate_failures do
        expect { run }.to raise_error(
          described_class::InvalidParameterError, 'QUERY_TEXT must be true or false, got: "flase"')
        expect(Gitlab::Database::PgAsh::ReportDocument).not_to have_received(:new)
      end
    end
  end

  describe 'FROM and TO' do
    let(:env) { { 'FROM' => ' 2026-10-15T08:00:00Z', 'TO' => '2026-10-15T09:05:00Z ' } }

    it 'passes the time range on without the surrounding spaces' do
      run

      expect(Gitlab::Database::PgAsh::ReportDocument).to have_received(:new)
        .with(from: '2026-10-15T08:00:00Z', to: '2026-10-15T09:05:00Z', with_query_text: true)
    end

    where(:case_name, :from, :to, :message) do
      [
        ['only a start', '2026-10-15T08:00:00Z', nil,
          'FROM and TO must both be set, got: FROM="2026-10-15T08:00:00Z" TO=nil'],
        ['only an end', '', '2026-10-15T09:05:00Z',
          'FROM and TO must both be set, got: FROM=nil TO="2026-10-15T09:05:00Z"'],
        ['a start without a time zone', '2026-10-15T08:00:00', '2026-10-15T09:05:00Z',
          'FROM must be an ISO 8601 time with a time zone, such as 2026-01-31T14:00:00Z, ' \
            'got: "2026-10-15T08:00:00"'],
        ['an end that is not ISO 8601', '2026-10-15T08:00:00Z', '2026-10-15 09:05 UTC',
          'TO must be an ISO 8601 time with a time zone, such as 2026-01-31T14:00:00Z, ' \
            'got: "2026-10-15 09:05 UTC"'],
        ['an end before the start', '2026-10-15T09:05:00Z', '2026-10-15T08:00:00Z',
          'TO must be at least a minute after FROM, ' \
            'got: FROM="2026-10-15T09:05:00Z" TO="2026-10-15T08:00:00Z"'],
        ['an end in the same minute as the start', '2026-10-15T08:00:10Z', '2026-10-15T08:00:50Z',
          'TO must be at least a minute after FROM, ' \
            'got: FROM="2026-10-15T08:00:10Z" TO="2026-10-15T08:00:50Z"'],
        ['a minute over 24 hours', '2026-10-14T08:00:00Z', '2026-10-15T08:01:00Z',
          'FROM and TO must be at most 24 hours apart, ' \
            'got: FROM="2026-10-14T08:00:00Z" TO="2026-10-15T08:01:00Z"']
      ]
    end

    with_them do
      let(:env) { { 'FROM' => from, 'TO' => to } }

      it 'names the rule that was broken and reads nothing', :aggregate_failures do
        expect { run }.to raise_error(described_class::InvalidParameterError, message)
        expect(Gitlab::Database::PgAsh::ReportDocument).not_to have_received(:new)
      end
    end

    context 'with a time range of exactly 24 hours, in another time zone' do
      let(:env) { { 'FROM' => '2026-10-14T13:30:00+05:30', 'TO' => '2026-10-15T13:30:00+05:30' } }

      it 'reads the report' do
        expect(run).to be(true)
      end
    end

    context 'with a start in the future', time_travel_to: '2026-10-15T08:00:00Z' do
      let(:env) { { 'FROM' => '2026-10-15T08:00:00Z', 'TO' => '2026-10-15T09:05:00Z' } }

      it 'does not report the last hour instead', :aggregate_failures do
        expect { run }.to raise_error(described_class::InvalidParameterError,
          'FROM must be in the past, got: FROM="2026-10-15T08:00:00Z" TO="2026-10-15T09:05:00Z"')
        expect(Gitlab::Database::PgAsh::ReportDocument).not_to have_received(:new)
      end
    end

    context 'with a start a minute ago and an end in the future', time_travel_to: '2026-10-15T08:01:00Z' do
      let(:env) { { 'FROM' => '2026-10-15T08:00:00Z', 'TO' => '2026-10-15T09:05:00Z' } }

      it 'reads the report' do
        expect(run).to be(true)
      end
    end

    context 'when the time range starts after the newest minute summary' do
      let(:env) { { 'FROM' => '2026-10-15T08:00:00Z', 'TO' => '2026-10-15T09:05:00Z' } }

      before do
        allow(report_document).to receive(:build).and_raise(
          Gitlab::Database::PgAsh::ReportDocument::NotSummarizedError, '2026-10-15T07:00:00Z')
      end

      it 'says where the data ends', :aggregate_failures do
        expect { run }.to raise_error(described_class::InvalidParameterError,
          'FROM must be before 2026-10-15T07:00:00Z, where the data that the report can read ends, ' \
            'got: FROM="2026-10-15T08:00:00Z" TO="2026-10-15T09:05:00Z"')
        expect(io.string).to be_empty
      end
    end

    context 'when the time range starts before the minute summaries that pg_ash keeps' do
      let(:env) { { 'FROM' => '2026-08-01T08:00:00Z', 'TO' => '2026-08-01T09:05:00Z' } }

      before do
        allow(report_document).to receive(:build).and_raise(Gitlab::Database::PgAsh::Report::InvalidWindowError)
      end

      it 'gives the limit and what it got', :aggregate_failures do
        expect { run }.to raise_error(described_class::InvalidParameterError,
          'The time range must start at most 30 days before the newest minute summary of pg_ash, ' \
            'got: FROM="2026-08-01T08:00:00Z" TO="2026-08-01T09:05:00Z"')
        expect(io.string).to be_empty
      end
    end
  end

  describe 'with the real document, reads and printer', time_travel_to: '2026-10-15T09:07:30Z' do
    let(:connection) { ApplicationRecord.connection }
    let(:env) { { 'FROM' => '2026-10-15T08:00:00Z', 'TO' => '2026-10-15T09:05:00Z', 'FORMAT' => output_format } }
    let(:installer) do
      instance_double(Gitlab::Database::PgAsh::Installer,
        installed_version: Gitlab::Database::PgAsh::VENDORED_VERSION, sampling_warning: nil)
    end

    def stub_reader(sql_pattern, rows)
      allow(Gitlab::Database::PgAsh).to receive(:execute).with(connection, sql_pattern).and_return(rows)
    end

    def load_row(avg_aas = '3.5', **columns)
      { 'avg_aas' => BigDecimal(avg_aas), 'peak_aas' => BigDecimal('9'), 'p99_aas' => BigDecimal('8.5'),
        'pct' => BigDecimal('100'), **columns }
    end

    def bucket(minute, avg_aas)
      load_row(avg_aas, 'wait_event_type' => 'Lock', 'bucket_start' => Time.utc(2026, 10, 15, 9, minute),
        'source' => 'rollup_1m')
    end

    before do
      allow(Gitlab::Database::PgAsh::ReportDocument).to receive(:new).and_call_original
      allow(Gitlab::Database::PgAsh::ReportPrinter).to receive(:new).and_call_original
      allow(Gitlab::Database::PgAsh::Installer).to receive(:new).and_return(installer)
      allow(connection).to receive(:transaction_open?).and_return(false)
      stub_application_setting(pg_ash_sampling_enabled: true)

      stub_reader(/SET LOCAL statement_timeout/, [])
      stub_reader(/last_rollup_1m_ts/, [{ 'watermark' => Time.utc(2026, 10, 15, 9, 6) }])
      stub_reader(/FROM pg_extension/, [{ 'schema' => 'public' }])
      stub_reader('SELECT metric, value FROM ash.status()', [
        { 'metric' => 'sample_interval', 'value' => 'PT1S' },
        { 'metric' => 'last_sample_ts', 'value' => '2026-10-15 09:07:29+00' }
      ])
      stub_reader(/ash\.top\( 'wait_event_type', since => '2026-10-15T08:00:00Z'::timestamptz/, [
        load_row('key' => 'Lock', 'source' => 'rollup_1m', 'period_start' => Time.utc(2026, 10, 15, 8, 0),
          'period_end' => Time.utc(2026, 10, 15, 9, 5))
      ])
      stub_reader(/ash\.top\( 'query_id', since => '2026-10-15T08:00:00Z'::timestamptz/, [load_row('key' => '42')])
      stub_reader(
        a_string_including(
          "'query_id', since => '2026-10-15T09:01:00Z'::timestamptz, until => '2026-10-15T09:03:00Z'::timestamptz",
          "wait_event_type => 'Lock'"
        ),
        [load_row('3', 'key' => '42')]
      )
      stub_reader(/ash\.timeline\( since => '2026-10-15T08:00:00Z'::timestamptz/,
        [bucket(0, '1'), bucket(1, '4'), bucket(2, '2')])
      stub_reader(/\.pg_stat_statements WHERE/, [
        { 'query_id' => '42', 'query' => "UPDATE t\n  SET a = 1 WHERE id = 2" }
      ])
    end

    context 'as JSON' do
      let(:output_format) { 'json' }

      it 'prints the requested range and its busiest minutes as one document', :aggregate_failures do
        expect(run).to be(true)

        document = Gitlab::Json::SafeParser.parse(io.string)
        expect(document).to include('installed' => true, 'supported' => true, 'total_avg_aas' => 3.5, 'errors' => [])
        expect(document['window']).to eq(
          'requested' => { 'from' => '2026-10-15T08:00:00Z', 'to' => '2026-10-15T09:05:00Z' },
          'read' => { 'from' => '2026-10-15T08:00:00Z', 'to' => '2026-10-15T09:05:00Z' },
          'covered' => { 'from' => '2026-10-15T08:00:00Z', 'to' => '2026-10-15T09:05:00Z', 'source' => 'rollup_1m' }
        )
        expect(document['data_quality']).to include(
          'all_sessions_sampled' => true, 'query_text_available' => true, 'warnings' => [],
          'pg_ash_status' => { 'sample_interval' => 'PT1S', 'last_sample_ts' => '2026-10-15 09:07:29+00' })
        expect(document['wait_event_types']).to eq([
          { 'wait_event_type' => 'Lock', 'avg_aas' => 3.5, 'peak_aas' => 9.0, 'p99_aas' => 8.5, 'pct' => 100.0 }
        ])
        expect(document['top_queries']).to eq([
          { 'query_id' => '42', 'query_text' => "UPDATE t\n  SET a = $1 WHERE id = $2", 'avg_aas' => 3.5,
            'peak_aas' => 9.0, 'p99_aas' => 8.5, 'pct' => 100.0 }
        ])
        expect(document['busiest_period']).to include(
          'from' => '2026-10-15T09:01:00Z', 'to' => '2026-10-15T09:03:00Z', 'total_avg_aas' => 3.0,
          'queries_available' => true)
        expect(document.dig('busiest_period', 'wait_event_types', 0, 'queries', 0)).to include(
          'query_id' => '42', 'avg_aas' => 3.0)
        expect(document['timeline']).to include(
          'bucket_seconds' => 60, 'buckets' => 3, 'buckets_with_samples' => 3,
          'columns' => %w[bucket_start total Lock],
          'rows' => [['2026-10-15T09:00:00Z', 1.0, 1.0], ['2026-10-15T09:01:00Z', 4.0, 4.0],
            ['2026-10-15T09:02:00Z', 2.0, 2.0]])
      end
    end

    context 'as text' do
      let(:output_format) { 'text' }

      it 'reads the requested range and its busiest minutes, and prints the report', :aggregate_failures do
        expect(run).to be(true)

        expect(io.string).to include("  Lock             3.50     9.00  8.50  100.00%\n")
        expect(io.string).to include('100.00%  UPDATE t SET a = $1 WHERE id = $2')
        expect(io.string).to include("  2026-10-15T09:00:00Z  2.50     4.00  2.50\n")
        expect(io.string).to include(
          "  2026-10-15T09:01:00Z to 2026-10-15T09:03:00Z (UTC), 3.00 average active sessions\n")
      end
    end
  end

  context 'when the report has sections that could not be read' do
    let(:document) { { installed: true, supported: true, errors: [{ section: :overview, message: 'failed' }] } }

    it 'prints the report and returns false', :aggregate_failures do
      expect(run).to be(false)
      expect(printer).to have_received(:print)
    end
  end

  context 'when pg_ash is not installed' do
    let(:document) { { installed: false } }

    it 'prints the report and returns true', :aggregate_failures do
      expect(run).to be(true)
      expect(printer).to have_received(:print)
    end
  end
end
