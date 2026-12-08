# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::ConnectedUsageCronWorker, feature_category: :artifact_registry do
  # The record's usage hour started 10h30m before now, inside the 11-hour window. A first run reads from
  # 2026-05-17, 90 days ago, and a rerun after it reads from 2026-08-14.
  let(:now) { Time.utc(2026, 8, 15, 10, 30) }
  let(:base_url) { 'https://artifact-registry.example.com' }
  let(:billing_client) { instance_double(Gitlab::BillingEvents::Client) }
  let(:worker) { described_class.new }

  let(:record) do
    {
      event_id: '0b6f9c4e-6a52-5c38-9f7e-2d8c1f4a7b10',
      event_type: 'artifact_registry_component',
      feature_qualified_name: 'artifact_registry_component/v1',
      unit_of_measure: 'components',
      quantity: 412,
      usage_at: '2026-08-15T00:03:12Z',
      period_start: '2026-08-15T00:00:00Z',
      namespace_id: '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f70',
      billing_entity_type: 'top_level_group',
      billing_entity_id: 2147483647
    }
  end

  subject(:perform) { worker.perform }

  around do |example|
    travel_to(now) { example.run }
  end

  before do
    stub_config(artifact_registry: { api_url: base_url })
    allow(ArtifactRegistry::ServiceCredential).to receive(:new)
      .and_return(instance_double(ArtifactRegistry::ServiceCredential, token: 'ar-service-credential'))

    allow(Gitlab::BillingEvents::Client).to receive(:new).and_return(billing_client)
    allow(billing_client).to receive_messages(emission_enabled?: true, track_billing_snapshot: nil)

    create(:service_access_token, expires_at: now + 1.day)

    %w[2026-05-17 2026-08-14].each do |since|
      stub_request(:get, "#{base_url}/api/gitlab/v1/billing/component_records")
        .with(query: hash_including('since' => since))
        .to_return(status: 200, body: { records: [record] }.to_json, headers: { 'Content-Type' => 'application/json' })
    end
  end

  it_behaves_like 'an idempotent worker' do
    it 'runs the connected usage service and logs its record counts', :aggregate_failures do
      expect_next_instance_of(ArtifactRegistry::ConnectedUsageService) do |service|
        expect(service).to receive(:execute).and_call_original
      end

      perform

      expect(worker.logging_extras).to eq(
        'extra.artifact_registry_connected_usage_cron_worker.records_read' => 1,
        'extra.artifact_registry_connected_usage_cron_worker.records_in_window' => 1,
        'extra.artifact_registry_connected_usage_cron_worker.records_sent' => 1,
        'extra.artifact_registry_connected_usage_cron_worker.status' => :success
      )
    end
  end

  context 'when the run is skipped' do
    before do
      stub_feature_flags(artifact_registry_usage_job: false)
    end

    it 'logs only the status' do
      perform

      expect(worker.logging_extras).to eq(
        'extra.artifact_registry_connected_usage_cron_worker.status' => :success
      )
    end
  end

  context 'when the instance has no active Cloud Connector token' do
    before do
      allow(::CloudConnector::ServiceAccessToken).to receive(:active_token_present?).and_return(false)
    end

    it 'logs the error and the reason' do
      perform

      expect(worker.logging_extras).to eq(
        'extra.artifact_registry_connected_usage_cron_worker.status' => :error,
        'extra.artifact_registry_connected_usage_cron_worker.reason' => :missing_token
      )
    end
  end
end
