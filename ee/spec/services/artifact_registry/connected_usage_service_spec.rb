# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::ConnectedUsageService, feature_category: :artifact_registry do
  using RSpec::Parameterized::TableSyntax

  # 11 hours before now is 2026-08-14T23:30:00Z, so a run after a recent success reads from 2026-08-14.
  # A run with no stored bound reads once from 90 days ago, the day 2026-05-17.
  let(:now) { Time.utc(2026, 8, 15, 10, 30) }
  let(:base_url) { 'https://artifact-registry.example.com' }
  let(:component_records_url) { "#{base_url}/api/gitlab/v1/billing/component_records" }
  let(:json_headers) { { 'Content-Type' => 'application/json' } }
  let(:page_two_cursor) { 'eyJzaW5jZSI6IjIwMjYtMDgtMTQiLCJkYXkiOjF9' }

  let(:service_credential) { instance_double(ArtifactRegistry::ServiceCredential, token: 'ar-service-credential') }
  let(:billing_client) { instance_double(Gitlab::BillingEvents::Client) }
  let(:sent_events) { [] }
  let(:log_lines) { [] }

  let(:in_window_record) do
    component_record(
      event_id: '0b6f9c4e-6a52-5c38-9f7e-2d8c1f4a7b10',
      namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f70',
      quantity: 412,
      usage_at: '2026-08-15T00:03:12Z'
    )
  end

  # Its usage_at is 10h50m before now, but its usage hour started 11h30m before now.
  let(:passed_window_record) do
    component_record(
      event_id: '5d2a7e1b-3c4f-5a6b-8c7d-9e0f1a2b3c4d',
      namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f71',
      quantity: 7,
      usage_at: '2026-08-14T23:40:00Z'
    )
  end

  let(:second_page_record) do
    component_record(
      event_id: '7c1e2d3f-4a5b-5c6d-8e7f-9a0b1c2d3e4f',
      namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f72',
      quantity: 3,
      usage_at: '2026-08-15T00:04:00Z'
    )
  end

  subject(:execute) { described_class.new.execute }

  around do |example|
    travel_to(now) { example.run }
  end

  before do
    stub_config(artifact_registry: { api_url: base_url })
    allow(ArtifactRegistry::ServiceCredential).to receive(:new).and_return(service_credential)

    allow(Gitlab::BillingEvents::Client).to receive(:new).and_return(billing_client)
    allow(billing_client).to receive(:emission_enabled?).and_return(true)
    allow(billing_client).to receive(:track_billing_snapshot) { |**args| sent_events << args }

    %i[info warn error].each do |level|
      allow(Gitlab::AppLogger).to receive(level) { |*args, **kwargs| log_lines << [level, args, kwargs] }
    end

    %i[track_exception log_exception].each do |method|
      allow(Gitlab::ErrorTracking).to receive(method) { |*args, **kwargs| log_lines << [method, args, kwargs] }
    end
  end

  def component_record(event_id:, namespace_id:, quantity:, usage_at:)
    {
      event_id: event_id,
      event_type: 'artifact_registry_component',
      feature_qualified_name: 'artifact_registry_component/v1',
      unit_of_measure: 'components',
      quantity: quantity,
      usage_at: usage_at,
      period_start: "#{usage_at.first(10)}T00:00:00Z",
      namespace_id: namespace_id,
      billing_entity_type: 'top_level_group',
      billing_entity_id: 2147483647
    }
  end

  def next_link(since, cursor = page_two_cursor)
    %(<#{component_records_url}?since=#{since}&cursor=#{cursor}>; rel="next")
  end

  # @note The query matches only the keys the contract fixes, so the job may also pass a limit.
  def stub_records_page(query:, records:, headers: json_headers)
    stub_request(:get, component_records_url)
      .with(query: hash_including(query))
      .to_return(status: 200, body: { records: records }.to_json, headers: headers)
  end

  def stub_two_pages(since:)
    stub_records_page(
      query: { 'since' => since },
      records: [in_window_record, passed_window_record],
      headers: json_headers.merge('Link' => next_link(since))
    )
    stub_records_page(query: { 'since' => since, 'cursor' => page_two_cursor }, records: [second_page_record])
  end

  def expected_snapshot(record)
    match(
      event_type: 'artifact_registry_component',
      category: 'artifact_registry',
      unit_of_measure: 'components',
      quantity: record[:quantity],
      namespace: nil,
      event_id: record[:event_id],
      timestamp: an_object_satisfying { |value| value.to_time.utc == Time.iso8601(record[:usage_at]) },
      metadata: {
        ar_namespace_id: record[:namespace_id],
        feature_qualified_name: 'artifact_registry_component/v1'
      }
    )
  end

  def records_request
    a_request(:get, %r{\A#{Regexp.escape(component_records_url)}})
  end

  def logged_text
    log_lines.map(&:inspect).join("\n")
  end

  def store_bound(started_at)
    ArtifactRegistry::ConnectedUsageBound.store!(started_at)
  end

  def stored_bound
    ArtifactRegistry::ConnectedUsageBound.last_run_started_at
  end

  def warning_payloads
    log_lines.filter_map do |level, args, kwargs|
      next unless level == :warn

      (args.first.is_a?(Hash) ? args.first : kwargs).stringify_keys
    end
  end

  def missed_days_warnings
    warning_payloads.select { |payload| payload.key?('missed_days') }
  end

  def named_days(payload)
    payload['missed_days']
  end

  shared_examples 'a run that ends without a request' do
    it 'reads no page, sends nothing, and leaves the bound unset', :aggregate_failures do
      execute

      expect(records_request).not_to have_been_made
      expect(sent_events).to be_empty
      expect(stored_bound).to be_nil
    end
  end

  context 'with a Cloud Connector token' do
    before do
      create(:service_access_token, expires_at: now + 1.day)
    end

    context 'when every page reads' do
      before do
        stub_two_pages(since: '2026-05-17')
      end

      it 'sends each in-window record once, as a snapshot with its event ID and no group' do
        execute

        expect(sent_events)
          .to contain_exactly(expected_snapshot(in_window_record), expected_snapshot(second_page_record))
      end

      it 'skips a record whose usage hour started more than 11 hours ago' do
        execute

        expect(sent_events.pluck(:event_id)).not_to include(passed_window_record[:event_id])
      end

      it 'returns the record counts of the run' do
        expect(execute.payload).to eq(records_read: 3, records_in_window: 2, records_sent: 2)
      end

      it 'reads every page from 90 days ago when no run has succeeded', :aggregate_failures do
        execute

        expect(a_request(:get, component_records_url).with(query: hash_including('since' => '2026-05-17')))
          .to have_been_made.twice
        expect(
          a_request(:get, component_records_url)
            .with(query: hash_including('since' => '2026-05-17', 'cursor' => page_two_cursor))
        ).to have_been_made.once
      end

      it 'stores the run start time once the last page is read and before the first send', :aggregate_failures do
        bound_while_paging = []
        bound_at_send = []

        stub_request(:get, component_records_url)
          .with(query: hash_including('since' => '2026-05-17', 'cursor' => page_two_cursor))
          .to_return do
            bound_while_paging << stored_bound
            travel(1.minute)

            { status: 200, body: { records: [second_page_record] }.to_json, headers: json_headers }
          end

        allow(billing_client).to receive(:track_billing_snapshot) do |**args|
          bound_at_send << stored_bound
          travel(1.minute)
          sent_events << args
        end

        execute

        expect(bound_while_paging).to eq([nil])
        expect(bound_at_send).to all(be_like_time(now))
        expect(bound_at_send.size).to eq(2)
        expect(stored_bound).to be_like_time(now)
      end
    end

    context 'when a record has a usage time that does not parse' do
      let(:unreadable_record) do
        component_record(
          event_id: '9e8d7c6b-5a4f-5e3d-8c2b-1a0f9e8d7c6b',
          namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f73',
          quantity: 5,
          usage_at: 'not-a-time'
        )
      end

      before do
        stub_records_page(query: { 'since' => '2026-05-17' }, records: [unreadable_record, in_window_record])
      end

      it 'skips the record and logs a warning naming its event ID', :aggregate_failures do
        execute

        expect(sent_events).to contain_exactly(expected_snapshot(in_window_record))
        expect(log_lines.map(&:inspect))
          .to include(a_string_including(':warn', 'does not parse', unreadable_record[:event_id]))
      end

      it 'drops the record while it pages, so the warning comes before the last page is read', :aggregate_failures do
        logs_when_the_last_page_is_read = nil

        stub_records_page(
          query: { 'since' => '2026-05-17' },
          records: [unreadable_record, in_window_record],
          headers: json_headers.merge('Link' => next_link('2026-05-17'))
        )
        stub_request(:get, component_records_url)
          .with(query: hash_including('since' => '2026-05-17', 'cursor' => page_two_cursor))
          .to_return do
            logs_when_the_last_page_is_read = log_lines.map(&:inspect)

            { status: 200, body: { records: [second_page_record] }.to_json, headers: json_headers }
          end

        execute

        expect(logs_when_the_last_page_is_read)
          .to include(a_string_including('does not parse', unreadable_record[:event_id]))
      end
    end

    context 'when a record carries a non-UTC offset' do
      let(:offset_record) do
        component_record(
          event_id: '7b6e4d2a-1c3f-4a58-9e0b-2d7c5a4f3e21',
          namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f73',
          quantity: 5,
          usage_at: '2026-08-15T05:33:12+05:30'
        )
      end

      before do
        stub_records_page(query: { 'since' => '2026-05-17' }, records: [offset_record])
      end

      it 'sends a record whose UTC usage hour is in the window, whatever its offset' do
        execute

        expect(sent_events).to contain_exactly(expected_snapshot(offset_record))
      end
    end

    context 'when a run succeeded before' do
      where(:last_run_started_at, :since) do
        Time.utc(2026, 8, 12, 10) | '2026-08-12'
        Time.utc(2026, 8, 15, 9, 30) | '2026-08-14'
      end

      with_them do
        before do
          store_bound(last_run_started_at)
          stub_two_pages(since: since)
        end

        it 'reads from the earlier of the day of now minus 11 hours and the day of that run', :aggregate_failures do
          execute

          expect(a_request(:get, component_records_url).with(query: hash_including('since' => since)))
            .to have_been_made.twice
          expect(stored_bound).to be_like_time(now)
        end
      end
    end

    context 'when a page fails' do
      let(:last_run_started_at) { Time.utc(2026, 8, 15, 9, 30) }

      where(:status, :code) do
        400 | 'bad_request'
        401 | 'unauthorized'
        404 | 'not_found'
        500 | 'internal_server_error'
      end

      with_them do
        before do
          store_bound(last_run_started_at)
          stub_records_page(
            query: { 'since' => '2026-08-14' },
            records: [in_window_record],
            headers: json_headers.merge('Link' => next_link('2026-08-14'))
          )
          stub_request(:get, component_records_url)
            .with(query: hash_including('since' => '2026-08-14', 'cursor' => page_two_cursor))
            .to_return(status: status, body: { code: code, message: 'failed' }.to_json, headers: json_headers)
        end

        it 'stops the run before any send and keeps the stored bound', :aggregate_failures do
          expect { execute }.not_to raise_error

          expect(sent_events).to be_empty
          expect(stored_bound).to be_like_time(last_run_started_at)
          expect(execute).to have_attributes(status: :error, reason: :page_failed)
        end
      end
    end

    context 'when the service repeats a cursor' do
      before do
        stub_records_page(
          query: { 'since' => '2026-05-17' },
          records: [in_window_record],
          headers: json_headers.merge('Link' => next_link('2026-05-17'))
        )
        stub_records_page(
          query: { 'since' => '2026-05-17', 'cursor' => page_two_cursor },
          records: [second_page_record],
          headers: json_headers.merge('Link' => next_link('2026-05-17'))
        )
      end

      it 'logs the repeated cursor, sends nothing, and stores no bound', :aggregate_failures do
        expect { execute }.not_to raise_error

        expect(logged_text).to include('repeated a cursor')
        expect(sent_events).to be_empty
        expect(stored_bound).to be_nil
        expect(execute).to have_attributes(status: :error, reason: :page_failed)
      end
    end

    context 'when the service cycles cursors' do
      let(:page_three_cursor) { 'eyJzaW5jZSI6IjIwMjYtMDgtMTUiLCJkYXkiOjF9' }

      before do
        stub_records_page(
          query: { 'since' => '2026-05-17' },
          records: [in_window_record],
          headers: json_headers.merge('Link' => next_link('2026-05-17'))
        )
        stub_records_page(
          query: { 'since' => '2026-05-17', 'cursor' => page_two_cursor },
          records: [second_page_record],
          headers: json_headers.merge('Link' => next_link('2026-05-17', page_three_cursor))
        )
        stub_records_page(
          query: { 'since' => '2026-05-17', 'cursor' => page_three_cursor },
          records: [],
          headers: json_headers.merge('Link' => next_link('2026-05-17', page_two_cursor))
        )
      end

      it 'logs the repeated cursor, sends nothing, and stores no bound', :aggregate_failures do
        expect { execute }.not_to raise_error

        expect(logged_text).to include('repeated a cursor')
        expect(sent_events).to be_empty
        expect(stored_bound).to be_nil
      end
    end

    context 'when the service predates the endpoint' do
      before do
        stub_request(:get, component_records_url)
          .with(query: hash_including('since' => '2026-05-17'))
          .to_return(status: 404, body: { code: 'not_found', message: 'not found' }.to_json, headers: json_headers)
      end

      it 'logs the failure, sends nothing, and stores no bound', :aggregate_failures do
        expect { execute }.not_to raise_error

        expect(logged_text).to include('stopped on a failed page', '2026-05-17')
        expect(sent_events).to be_empty
        expect(stored_bound).to be_nil
      end
    end

    context 'when the client changes the path during the run' do
      before do
        stub_two_pages(since: '2026-05-17')
        allow(billing_client).to receive(:emission_enabled?) { sent_events.empty? }
      end

      it 'stops sending, logs the stop, and keeps the start time it stored', :aggregate_failures do
        stub_records_page(
          query: { 'since' => '2026-05-17', 'cursor' => page_two_cursor },
          records: [
            second_page_record,
            component_record(
              event_id: '2f8c4a1b-6d3e-4c7a-9b5d-8e0f1a2b3c4d',
              namespace_id: second_page_record[:namespace_id],
              quantity: 1,
              usage_at: '2026-08-15T00:05:00Z'
            )
          ]
        )

        execute

        expect(sent_events.size).to eq(1)
        expect(logged_text).to include('the billing path changed to air-gapped during the run')
        expect(
          log_lines.filter_map { |_level, args, _kwargs| args.first['unsent_count'] if args.first.is_a?(Hash) }
        ).to eq([2])
        expect(stored_bound).to be_like_time(now)
      end

      context 'when the licence turns offline during the run', :request_store do
        before do
          online_license = build(:license, data: build(:gitlab_license, :online).export)
          offline_license = build(:license, data: build(:gitlab_license, :offline).export)
          loaded_license = online_license

          allow(Gitlab::BillingEvents::Client).to receive(:new).and_call_original
          client = Gitlab::BillingEvents::Client.new
          allow(client).to receive(:track_billing_snapshot) do |**args|
            sent_events << args
            loaded_license = offline_license
          end
          allow(Gitlab::BillingEvents::Client).to receive(:new).and_return(client)

          allow(License).to receive(:load_license) { loaded_license }
          License.reset_current
        end

        it 'stops sending when the real billing events client reads an offline licence, and logs the stop',
          :aggregate_failures do
          execute

          expect(sent_events.size).to eq(1)
          expect(logged_text).to include('the billing path changed to air-gapped during the run')
          expect(License).to have_received(:load_license).at_least(:twice)
        end
      end
    end

    context 'when records passed their billing window after the last successful run' do
      # The last run started 12 hours before now, so the 5-minute margin reaches back to 22:25.
      let(:last_run_started_at) { Time.utc(2026, 8, 14, 22, 30) }

      before do
        store_bound(last_run_started_at)
      end

      context 'when the gap since that run is 12 hours' do
        # Both usage hours started by 23:00, so both windows ended by 10:00, before this run.
        let(:missed_record) do
          component_record(
            event_id: '1a2b3c4d-5e6f-5a7b-8c9d-0e1f2a3b4c5d',
            namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f80',
            quantity: 4,
            usage_at: '2026-08-14T22:40:00Z'
          )
        end

        let(:missed_record_of_another_namespace) do
          component_record(
            event_id: '2b3c4d5e-6f7a-5b8c-9d0e-1f2a3b4c5d6e',
            namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f81',
            quantity: 6,
            usage_at: '2026-08-14T23:20:00Z'
          )
        end

        before do
          stub_records_page(
            query: { 'since' => '2026-08-14' },
            records: [missed_record, missed_record_of_another_namespace, in_window_record]
          )
        end

        it 'logs one warning that names the UTC day of those records once, and no day still in window',
          :aggregate_failures do
          execute

          expect(missed_days_warnings.size).to eq(1)
          expect(named_days(missed_days_warnings.first)).to contain_exactly('2026-08-14')
        end
      end

      context 'when a record lands near the start of the last successful run' do
        where(:usage_at, :warning_count, :expected_days) do
          '2026-08-14T22:28:00Z' | 1 | ['2026-08-14']
          '2026-08-14T22:20:00Z' | 0 | []
        end

        with_them do
          before do
            stub_records_page(
              query: { 'since' => '2026-08-14' },
              records: [
                component_record(
                  event_id: '3c4d5e6f-7a8b-5c9d-8e0f-2a3b4c5d6e7f',
                  namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f82',
                  quantity: 2,
                  usage_at: usage_at
                ),
                in_window_record
              ]
            )
          end

          it 'names its day only when it is less than 5 minutes before that run start or later',
            :aggregate_failures do
            execute

            expect(missed_days_warnings.size).to eq(warning_count)
            expect(missed_days_warnings.flat_map { |payload| named_days(payload) }).to match_array(expected_days)
          end
        end
      end

      context 'when a page fails' do
        before do
          stub_records_page(
            query: { 'since' => '2026-08-14' },
            records: [
              component_record(
                event_id: '4d5e6f7a-8b9c-5d0e-9f1a-3b4c5d6e7f8a',
                namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f83',
                quantity: 9,
                usage_at: '2026-08-14T22:40:00Z'
              )
            ],
            headers: json_headers.merge('Link' => next_link('2026-08-14'))
          )
          stub_request(:get, component_records_url)
            .with(query: hash_including('since' => '2026-08-14', 'cursor' => page_two_cursor))
            .to_return(status: 500, body: { code: 'internal_server_error', message: 'failed' }.to_json,
              headers: json_headers)
        end

        it 'logs no missed-days warning, because the run is not successful' do
          execute

          expect(missed_days_warnings).to be_empty
        end
      end
    end

    context 'when the gap since the last successful run is just under 11 hours' do
      # The gap is 10h40m, but the record's usage hour started at 23:00, so its window ended at 10:00.
      let(:missed_record) do
        component_record(
          event_id: '5e6f7a8b-9c0d-5e1f-8a2b-4c5d6e7f8a9b',
          namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f84',
          quantity: 11,
          usage_at: '2026-08-14T23:58:00Z'
        )
      end

      before do
        store_bound(Time.utc(2026, 8, 14, 23, 50))
        stub_records_page(query: { 'since' => '2026-08-14' }, records: [missed_record, in_window_record])
      end

      it 'logs one warning that names the day of the record whose window passed', :aggregate_failures do
        execute

        expect(missed_days_warnings.size).to eq(1)
        expect(named_days(missed_days_warnings.first)).to contain_exactly('2026-08-14')
      end
    end

    context 'when the last successful run was an hour earlier' do
      # The record whose window passed is older than that run, so that run read it inside its window.
      before do
        store_bound(Time.utc(2026, 8, 15, 9, 30))
        stub_two_pages(since: '2026-08-14')
      end

      it 'logs nothing' do
        execute

        expect(log_lines).to be_empty
      end
    end

    context 'when the last day of a month has a record written late' do
      # The usage hour starts at 20:00, so the 11 hours would end at 07:00; the month cutoff ends it at 01:00.
      let(:late_record) do
        component_record(
          event_id: '6f7a8b9c-0d1e-5f2a-9b3c-5d6e7f8a9b0c',
          namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f85',
          quantity: 13,
          usage_at: '2026-08-31T20:10:00Z'
        )
      end

      where(:now, :warning_count, :expected_days) do
        Time.utc(2026, 9, 1, 1, 30) | 1 | ['2026-08-31']
        Time.utc(2026, 9, 1, 0, 30) | 0 | []
      end

      with_them do
        before do
          store_bound(Time.utc(2026, 8, 31, 20))
          stub_records_page(query: { 'since' => '2026-08-31' }, records: [late_record])
        end

        it 'still sends the record, and names its day once the run is after 01:00 UTC on the 1st',
          :aggregate_failures do
          execute

          expect(sent_events.pluck(:event_id)).to contain_exactly(late_record[:event_id])
          expect(missed_days_warnings.size).to eq(warning_count)
          expect(missed_days_warnings.flat_map { |payload| named_days(payload) }).to match_array(expected_days)
        end
      end
    end

    context 'when no run has succeeded before' do
      let(:oldest_record) do
        component_record(
          event_id: '7a8b9c0d-1e2f-5a3b-8c4d-6e7f8a9b0c1d',
          namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f86',
          quantity: 17,
          usage_at: '2026-05-17T00:03:00Z'
        )
      end

      let(:month_old_record) do
        component_record(
          event_id: '8b9c0d1e-2f3a-5b4c-9d5e-7f8a9b0c1d2e',
          namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f86',
          quantity: 19,
          usage_at: '2026-07-31T00:03:00Z'
        )
      end

      before do
        stub_records_page(
          query: { 'since' => '2026-05-17' },
          records: [oldest_record, month_old_record, passed_window_record, in_window_record]
        )
      end

      it 'reads once from 90 days ago and names every day with a record whose window passed', :aggregate_failures do
        execute

        expect(a_request(:get, component_records_url).with(query: hash_including('since' => '2026-05-17')))
          .to have_been_made.once
        expect(missed_days_warnings.size).to eq(1)
        expect(named_days(missed_days_warnings.first)).to contain_exactly('2026-05-17', '2026-07-31', '2026-08-14')
        expect(sent_events.pluck(:event_id)).to contain_exactly(in_window_record[:event_id])
      end
    end

    context 'when the path changes after the first send' do
      # Every record is inside its window; the previous run started at 21:00, so the margin reaches back to 20:55.
      let(:now) { Time.utc(2026, 8, 15, 5, 30) }

      let(:sent_record) do
        component_record(
          event_id: '9c0d1e2f-3a4b-5c5d-8e6f-8a9b0c1d2e3f',
          namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f87',
          quantity: 23,
          usage_at: '2026-08-14T22:00:00Z'
        )
      end

      let(:unread_record) do
        component_record(
          event_id: '0d1e2f3a-4b5c-5d6e-9f7a-9b0c1d2e3f4a',
          namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f88',
          quantity: 29,
          usage_at: '2026-08-15T02:00:00Z'
        )
      end

      where(:earlier_record_usage_at, :expected_days) do
        '2026-08-14T20:10:00Z' | ['2026-08-15']
        '2026-08-14T20:58:00Z' | %w[2026-08-14 2026-08-15]
      end

      with_them do
        before do
          earlier_record = component_record(
            event_id: '1e2f3a4b-5c6d-5e7f-8a8b-0c1d2e3f4a5b',
            namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f89',
            quantity: 31,
            usage_at: earlier_record_usage_at
          )

          store_bound(Time.utc(2026, 8, 14, 21))
          stub_records_page(query: { 'since' => '2026-08-14' }, records: [sent_record, earlier_record, unread_record])
          allow(billing_client).to receive(:emission_enabled?) { sent_events.empty? }
        end

        it 'names in the stop log the days of the unsent records that no earlier run read', :aggregate_failures do
          execute

          stop_log = warning_payloads.find { |payload| payload['message'].to_s.match?(/path/i) }

          expect(sent_events.pluck(:event_id)).to contain_exactly(sent_record[:event_id])
          expect(stop_log).to be_present
          expect(named_days(stop_log)).to match_array(expected_days)
        end
      end
    end

    context 'when the client puts the instance on the air-gapped path' do
      before do
        allow(billing_client).to receive(:emission_enabled?).and_return(false)
      end

      it_behaves_like 'a run that ends without a request'
    end

    context 'when the ops flag is off' do
      before do
        stub_feature_flags(artifact_registry_usage_job: false)
      end

      it_behaves_like 'a run that ends without a request'
    end

    context 'on GitLab.com', :saas do
      it_behaves_like 'a run that ends without a request'
    end
  end

  context 'without a usable Cloud Connector token' do
    shared_examples 'a run skipped for the missing token' do
      it_behaves_like 'a run that ends without a request'

      it 'logs the skip' do
        execute

        expect(logged_text).to include('holds no active Cloud Connector token')
      end
    end

    context 'when the instance holds no token' do
      it_behaves_like 'a run skipped for the missing token'
    end

    context 'when the token expired' do
      before do
        create(:service_access_token, expires_at: now - 1.day)
      end

      it_behaves_like 'a run skipped for the missing token'
    end

    context 'when the client puts the instance on the air-gapped path' do
      before do
        allow(billing_client).to receive(:emission_enabled?).and_return(false)
      end

      it 'does not check the token, so it logs no token skip' do
        execute

        expect(logged_text).not_to include('holds no active Cloud Connector token')
      end
    end
  end

  context 'when the instance has no registry address' do
    where(:artifact_registry_config) do
      [
        {},
        { api_url: '' }
      ]
    end

    with_them do
      before do
        stub_config(artifact_registry: artifact_registry_config)
      end

      it_behaves_like 'a run that ends without a request'

      it 'writes no log line, though it also has no Cloud Connector token' do
        execute

        expect(log_lines).to be_empty
      end
    end
  end
end
