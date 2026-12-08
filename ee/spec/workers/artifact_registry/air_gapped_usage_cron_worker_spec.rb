# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::AirGappedUsageCronWorker, feature_category: :artifact_registry do
  # Relative to today, so the row the run writes falls in an existing partition of the local billing store.
  let(:today) { Time.current.utc.to_date }
  let(:yesterday) { today - 1 }
  let(:now) { Time.utc(today.year, today.month, today.day, 1) }
  let(:since) { (today - 90).iso8601 }
  let(:base_url) { 'https://artifact-registry.example.com' }
  let(:component_records_url) { "#{base_url}/api/gitlab/v1/billing/component_records" }
  let(:worker) { described_class.new }

  let(:records) do
    [
      component_record(namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f70', quantity: 412),
      component_record(namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f71', quantity: 7)
    ]
  end

  subject(:perform) { worker.perform }

  around do |example|
    travel_to(now) { example.run }
  end

  before do
    stub_config(artifact_registry: { api_url: base_url })
    allow(ArtifactRegistry::ServiceCredential).to receive(:new)
      .and_return(instance_double(ArtifactRegistry::ServiceCredential, token: 'ar-service-credential'))

    allow(License).to receive(:current).and_return(build(:license, data: build(:gitlab_license, :offline).export))

    stub_request(:get, component_records_url)
      .with(query: hash_including('since' => since))
      .to_return(status: 200, body: { records: records }.to_json, headers: { 'Content-Type' => 'application/json' })
  end

  def component_record(namespace_id:, quantity:)
    {
      event_id: SecureRandom.uuid,
      event_type: 'artifact_registry_component',
      feature_qualified_name: 'artifact_registry_component/v1',
      unit_of_measure: 'components',
      quantity: quantity,
      usage_at: "#{yesterday.iso8601}T00:03:12Z",
      period_start: "#{yesterday.iso8601}T00:00:00Z",
      namespace_id: namespace_id,
      billing_entity_type: 'top_level_group',
      billing_entity_id: 2147483647
    }
  end

  def store_rows
    Utilization::BillableUsage::DailyNamespaceAggregate.where(event_type: 'artifact_registry_component')
  end

  it 'is scheduled once a day at 01:00 UTC' do
    expect(Gitlab::SidekiqConfig.cron_jobs['artifact_registry_air_gapped_usage_cron_worker'])
      .to include('class' => described_class.name, 'cron' => '0 1 * * * UTC')
  end

  it_behaves_like 'an idempotent worker' do
    it 'writes the summed day once, however often it runs' do
      perform_idempotent_work

      expect(store_rows).to contain_exactly(have_attributes(usage_date: yesterday, quantity: 419))
    end
  end

  it 'runs the air-gapped usage service and logs a successful run', :aggregate_failures do
    expect_next_instance_of(ArtifactRegistry::AirGappedUsageService) do |service|
      expect(service).to receive(:execute).and_call_original
    end

    perform

    expect(worker.logging_extras)
      .to include('extra.artifact_registry_air_gapped_usage_cron_worker.status' => :success)
  end

  context 'when a page fails' do
    before do
      stub_request(:get, component_records_url)
        .with(query: hash_including('since' => since))
        .to_return(status: 500, body: { code: 'internal_server_error', message: 'failed' }.to_json,
          headers: { 'Content-Type' => 'application/json' })
    end

    it 'logs a failed run and writes no row', :aggregate_failures do
      perform

      expect(worker.logging_extras)
        .to include('extra.artifact_registry_air_gapped_usage_cron_worker.status' => :error)
      expect(store_rows).to be_empty
    end
  end
end
