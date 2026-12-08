# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::AirGappedUsageService, feature_category: :artifact_registry do
  using RSpec::Parameterized::TableSyntax

  # Relative to today, so every row the run writes falls in an existing partition of the local billing store.
  let(:today) { Time.current.utc.to_date }
  let(:now) { Time.utc(today.year, today.month, today.day, 1) }
  let(:since) { (today - 90).iso8601 }

  let(:base_url) { 'https://artifact-registry.example.com' }
  let(:component_records_url) { "#{base_url}/api/gitlab/v1/billing/component_records" }
  let(:json_headers) { { 'Content-Type' => 'application/json' } }
  let(:page_two_cursor) { 'eyJzaW5jZSI6IjIwMjYtMDgtMTQiLCJkYXkiOjF9' }
  let(:feature_qualified_name) { 'artifact_registry_component/v1' }

  let(:license) { license_of_kind(:offline) }
  let(:log_lines) { [] }

  subject(:execute) { described_class.new.execute }

  around do |example|
    travel_to(now) { example.run }
  end

  before do
    stub_config(artifact_registry: { api_url: base_url })
    allow(ArtifactRegistry::ServiceCredential).to receive(:new)
      .and_return(instance_double(ArtifactRegistry::ServiceCredential, token: 'ar-service-credential'))

    allow(License).to receive(:current) { license }

    %i[info warn error].each do |level|
      allow(Gitlab::AppLogger).to receive(level) { |*args, **kwargs| log_lines << [level, args, kwargs] }
    end

    %i[track_exception log_exception].each do |method|
      allow(Gitlab::ErrorTracking).to receive(method) { |*args, **kwargs| log_lines << [method, args, kwargs] }
    end

    stub_records_page(records: [])
  end

  def license_of_kind(kind)
    build(:license, data: build(:gitlab_license, kind).export)
  end

  def component_record(namespace_id:, day:, quantity:, usage_at: "#{day.iso8601}T00:03:12Z")
    {
      event_id: SecureRandom.uuid,
      event_type: 'artifact_registry_component',
      feature_qualified_name: feature_qualified_name,
      unit_of_measure: 'components',
      quantity: quantity,
      usage_at: usage_at,
      period_start: "#{day.iso8601}T00:00:00Z",
      namespace_id: namespace_id,
      billing_entity_type: 'top_level_group',
      billing_entity_id: 2147483647
    }
  end

  # @note The query matches only the keys the contract fixes, so the job may also pass a limit.
  def stub_records_page(records:, cursor: nil, next_cursor: nil)
    query = { 'since' => since, 'cursor' => cursor }.compact
    headers = json_headers
    headers = headers.merge('Link' => next_link(next_cursor)) if next_cursor

    stub_request(:get, component_records_url)
      .with(query: hash_including(query))
      .to_return(status: 200, body: { records: records }.to_json, headers: headers)
  end

  def stub_two_pages(first_page:, second_page:)
    stub_records_page(records: first_page, next_cursor: page_two_cursor)
    stub_records_page(records: second_page, cursor: page_two_cursor)
  end

  def next_link(cursor)
    %(<#{component_records_url}?since=#{since}&cursor=#{cursor}>; rel="next")
  end

  def records_request
    a_request(:get, %r{\A#{Regexp.escape(component_records_url)}})
  end

  def store_rows
    Utilization::BillableUsage::DailyNamespaceAggregate.where(event_type: 'artifact_registry_component')
  end

  def day_figures
    store_rows.pluck(:usage_date, :quantity).to_h { |usage_date, quantity| [usage_date, quantity.to_i] }
  end

  def store_bound(started_at)
    ArtifactRegistry::ConnectedUsageBound.store!(started_at)
  end

  def stored_bound
    ArtifactRegistry::ConnectedUsageBound.last_run_started_at
  end

  def warnings_naming(day)
    log_lines.count { |line| line.first == :warn && line.inspect.include?(day.iso8601) }
  end

  def failures_naming(day)
    failure_levels = %i[warn error track_exception log_exception]

    log_lines.count { |line| failure_levels.include?(line.first) && line.inspect.include?(day.iso8601) }
  end

  def wrap_snapshots(&handler)
    allow(Gitlab::BillingEvents::Client).to receive(:new).and_wrap_original do |new_client|
      new_client.call.tap do |client|
        allow(client).to receive(:track_billing_snapshot).and_wrap_original(&handler)
      end
    end
  end

  def usage_date_of(timestamp)
    Time.zone.parse(timestamp.to_s).utc.to_date
  end

  shared_examples 'a run that ends without a request' do
    it 'reads no page and writes no row', :aggregate_failures do
      execute

      expect(records_request).not_to have_been_made
      expect(store_rows).to be_empty
    end
  end

  context 'on an instance on the air-gapped path' do
    let(:yesterday) { today - 1 }
    let(:two_days_ago) { today - 2 }
    let(:first_namespace_id) { '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f70' }
    let(:second_namespace_id) { '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f71' }

    let(:first_page) do
      [
        component_record(namespace_id: first_namespace_id, day: two_days_ago, quantity: 5),
        component_record(namespace_id: first_namespace_id, day: yesterday, quantity: 412)
      ]
    end

    let(:second_page) do
      [
        component_record(namespace_id: second_namespace_id, day: two_days_ago, quantity: 3),
        component_record(namespace_id: second_namespace_id, day: yesterday, quantity: 7),
        component_record(namespace_id: second_namespace_id, day: today, quantity: 9)
      ]
    end

    before do
      stub_two_pages(first_page: first_page, second_page: second_page)
    end

    context 'with an offline or a legacy licence and no Cloud Connector token' do
      where(:license_kind) { %i[offline legacy] }

      with_them do
        let(:license) { license_of_kind(license_kind) }

        it 'writes each completed day as one row summed across namespaces and pages, with no root namespace',
          :aggregate_failures do
          response = execute

          expect(store_rows).to contain_exactly(
            have_attributes(
              usage_date: two_days_ago, quantity: 8, root_namespace_id: nil, operation_type: nil,
              feature_qualified_name: feature_qualified_name, unit_of_measure: 'components'
            ),
            have_attributes(
              usage_date: yesterday, quantity: 419, root_namespace_id: nil, operation_type: nil,
              feature_qualified_name: feature_qualified_name, unit_of_measure: 'components'
            )
          )
          expect(response.payload).to eq(days_to_write: 2, days_written: 2, days_unchanged: 0, days_failed: 0)
        end
      end
    end

    it 'reads every page from 90 days ago', :aggregate_failures do
      execute

      expect(a_request(:get, component_records_url).with(query: hash_including('since' => since)))
        .to have_been_made.twice
      expect(
        a_request(:get, component_records_url)
          .with(query: hash_including('since' => since, 'cursor' => page_two_cursor))
      ).to have_been_made.once
    end

    it 'writes no row for the current day, which is not complete yet' do
      execute

      expect(day_figures).not_to have_key(today)
    end

    it 'leaves the quantity of each day unchanged when it runs again', :aggregate_failures do
      described_class.new.execute
      response = described_class.new.execute

      expect(store_rows.count).to eq(2)
      expect(day_figures).to eq(two_days_ago => 8, yesterday => 419)
      expect(response.payload).to include(days_written: 0, days_unchanged: 2)
    end

    it 'sends no snapshot for a day the store already holds, and leaves that row unchanged', :aggregate_failures do
      execute

      row = store_rows.find_by(usage_date: yesterday)
      row.update_columns(updated_at: now - 1.day)
      events_count = row.events_count
      updated_at = row.updated_at
      snapshot_calls = []

      wrap_snapshots do |track, **args|
        snapshot_calls << args
        track.call(**args)
      end

      described_class.new.execute

      expect(snapshot_calls).to be_empty

      row.reload

      expect(row.events_count).to eq(events_count)
      expect(row.updated_at).to eq(updated_at)
    end

    it 'never stores a connected bound' do
      execute

      expect(stored_bound).to be_nil
    end

    context 'when a connected run stored a bound' do
      let(:bound_day) { today - 3 }
      let(:bound) { Time.utc(bound_day.year, bound_day.month, bound_day.day, 10) }

      let(:first_page) do
        [
          component_record(namespace_id: first_namespace_id, day: today - 4, quantity: 11),
          component_record(namespace_id: first_namespace_id, day: bound_day, quantity: 13),
          component_record(namespace_id: first_namespace_id, day: two_days_ago, quantity: 5),
          component_record(namespace_id: first_namespace_id, day: yesterday, quantity: 412)
        ]
      end

      let(:second_page) { [] }

      before do
        store_bound(bound)
      end

      it 'writes no day on or before the bound day, and leaves the bound unchanged', :aggregate_failures do
        execute

        expect(day_figures).to eq(two_days_ago => 5, yesterday => 412)
        expect(stored_bound).to be_like_time(bound)
      end

      it 'logs no bound-day warning when no record of the bound day is after the bound' do
        execute

        expect(warnings_naming(bound_day)).to eq(0)
      end

      context 'when a record of the bound day is after the bound' do
        let(:second_page) do
          [component_record(namespace_id: second_namespace_id, day: bound_day, quantity: 2,
            usage_at: "#{bound_day.iso8601}T11:00:00Z")]
        end

        it 'logs one warning naming the bound day, and still does not write it', :aggregate_failures do
          execute

          expect(warnings_naming(bound_day)).to eq(1)
          expect(day_figures).not_to have_key(bound_day)
        end
      end
    end

    context 'when the local billing store is off' do
      before do
        stub_feature_flags(local_billing_persistence: false)
      end

      it 'rolls back every day, logs each day as failed, and returns an error', :aggregate_failures do
        response = execute

        expect(store_rows).to be_empty
        expect(failures_naming(two_days_ago)).to be_positive
        expect(failures_naming(yesterday)).to be_positive
        expect(response).to be_error
      end
    end

    context 'when the store write of one day lands with another quantity' do
      before do
        wrap_snapshots do |track, **args|
          if usage_date_of(args[:timestamp]) == two_days_ago
            track.call(**args, quantity: args[:quantity] + 1)
          else
            track.call(**args)
          end
        end
      end

      it 'rolls that day back, logs it as failed, and still writes the next day', :aggregate_failures do
        response = execute

        expect(day_figures).to eq(yesterday => 419)
        expect(failures_naming(two_days_ago)).to be_positive
        expect(response.payload).to eq(days_to_write: 2, days_written: 1, days_unchanged: 0, days_failed: 1)
      end

      it 'keeps the row an earlier run wrote for that day' do
        create(:billable_usage_daily_namespace_aggregate,
          usage_date: two_days_ago, event_type: 'artifact_registry_component', unit_of_measure: 'components',
          feature_qualified_name: feature_qualified_name, quantity: 6)

        execute

        expect(day_figures).to eq(two_days_ago => 6, yesterday => 419)
      end
    end

    context 'when a page fails' do
      where(:status, :code) do
        400 | 'bad_request'
        401 | 'unauthorized'
        404 | 'not_found'
        500 | 'internal_server_error'
      end

      with_them do
        before do
          stub_request(:get, component_records_url)
            .with(query: hash_including('since' => since, 'cursor' => page_two_cursor))
            .to_return(status: status, body: { code: code, message: 'failed' }.to_json, headers: json_headers)
        end

        it 'writes no day, logs an error, and returns an error', :aggregate_failures do
          response = nil

          expect { response = execute }.not_to raise_error

          expect(store_rows).to be_empty
          expect(log_lines.map(&:first)).to include(:error).or include(:track_exception).or include(:log_exception)
          expect(response).to be_error
        end
      end
    end

    context 'when a record has no readable day or quantity' do
      where(:attribute, :value) do
        :period_start | 'not-a-time'
        :period_start | nil
        :quantity     | '7'
      end

      with_them do
        let(:second_page) do
          [component_record(namespace_id: second_namespace_id, day: yesterday, quantity: 7).merge(attribute => value)]
        end

        it 'writes no day, logs the failed page, and returns an error', :aggregate_failures do
          response = execute

          expect(store_rows).to be_empty
          expect(log_lines.map(&:first)).to include(:log_exception)
          expect(response.reason).to eq(:page_failed)
        end
      end
    end

    context 'when Artifact Registry repeats a cursor' do
      before do
        stub_records_page(records: second_page, cursor: page_two_cursor, next_cursor: page_two_cursor)
      end

      it 'stops reading, writes no day, and returns an error', :aggregate_failures do
        response = execute

        expect(
          a_request(:get, component_records_url)
            .with(query: hash_including('since' => since, 'cursor' => page_two_cursor))
        ).to have_been_made.once
        expect(store_rows).to be_empty
        expect(response.reason).to eq(:page_failed)
      end
    end

    context 'when the read-back of a day raises a database error' do
      let(:snapshot_days) { [] }

      before do
        snapshot_sent = false

        wrap_snapshots do |track, **args|
          snapshot_days << args[:timestamp].to_date
          track.call(**args)
          snapshot_sent = true
        end

        allow(Utilization::BillableUsage::DailyNamespaceAggregate).to receive(:instance_quantity_for)
          .and_wrap_original do |original, **kwargs|
            next original.call(**kwargs) unless snapshot_sent

            snapshot_sent = false
            raise ActiveRecord::StatementInvalid, 'canceling statement due to statement timeout'
          end
      end

      it 'rolls back each day after its snapshot, tracks each as failed, and returns an error', :aggregate_failures do
        response = execute

        expect(snapshot_days).to contain_exactly(two_days_ago, yesterday)
        expect(store_rows).to be_empty
        expect(failures_naming(two_days_ago)).to be_positive
        expect(failures_naming(yesterday)).to be_positive
        expect(response.reason).to eq(:day_failed)
      end
    end

    context 'when the licence turns online during the run', :request_store do
      let(:snapshots) { [] }

      before do
        current_license = license_of_kind(:offline)
        allow(License).to receive(:current).and_call_original
        allow(License).to receive(:load_license) { current_license }
        allow(Gitlab::Tracking).to receive(:billing_event)

        wrap_snapshots do |track, **args|
          snapshots << args
          track.call(**args)
          current_license = license_of_kind(:online)
        end

        License.reset_current
      end

      it 'hands no later day to the billing events client', :aggregate_failures do
        response = execute

        expect(snapshots.size).to eq(1)
        expect(Gitlab::Tracking).not_to have_received(:billing_event)
        expect(License).to have_received(:load_license).at_least(:twice)

        path_change = log_lines.filter_map do |level, args, _kwargs|
          payload = args.first
          next unless level == :warn && payload.is_a?(Hash)
          next unless payload['message'].to_s.include?('the billing path changed to connected during the run')

          payload
        end

        expect(path_change.size).to eq(1)
        expect(path_change.first['unwritten_count']).to eq(1)
        expect(response).to be_success
        expect(response.payload).to eq(days_to_write: 2, days_written: 1, days_unchanged: 0, days_failed: 0)
      end
    end

    context 'on a late run' do
      let(:now) { Time.utc(today.year, today.month, today.day, 9, 30) }

      let(:first_page) do
        [
          component_record(namespace_id: first_namespace_id, day: today - 5, quantity: 4),
          component_record(namespace_id: first_namespace_id, day: today - 4, quantity: 6)
        ]
      end

      # Its usage time is on the next UTC day, but the record belongs to the day of its period_start.
      let(:second_page) do
        [component_record(namespace_id: second_namespace_id, day: today - 4, quantity: 1,
          usage_at: "#{(today - 3).iso8601}T00:00:05Z")]
      end

      it 'lands each figure on the day its records start, not on the day of the run or of a usage time' do
        execute

        expect(day_figures).to eq((today - 5) => 4, (today - 4) => 7)
      end
    end
  end

  context 'when the ops flag is off' do
    before do
      stub_feature_flags(artifact_registry_usage_job: false)
    end

    it_behaves_like 'a run that ends without a request'
  end

  context 'on GitLab.com', :saas do
    before do
      allow_next_instance_of(Gitlab::BillingEvents::Client) do |client|
        allow(client).to receive(:emission_enabled?).and_return(false)
      end
    end

    it_behaves_like 'a run that ends without a request'
  end

  context 'when the client puts the instance on the connected path' do
    where(:license_kind) { [:online, nil] }

    with_them do
      let(:license) { license_kind && license_of_kind(license_kind) }

      it_behaves_like 'a run that ends without a request'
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

      it 'writes no log line' do
        execute

        expect(log_lines).to be_empty
      end
    end
  end
end
