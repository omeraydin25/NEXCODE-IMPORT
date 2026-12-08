# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Entities::SystemHook, feature_category: :webhooks do
  let(:hook) { build_stubbed(:system_hook) }

  subject(:json) { described_class.new(hook).as_json }

  it 'exposes the hook attributes, organization_id and the delivery logging settings' do
    expect(json.keys).to contain_exactly(
      :id, :name, :description, :alert_status, :created_at, :disabled_until, :enable_ssl_verification,
      :tag_push_events, :merge_requests_events, :push_events, :repository_update_events, :url,
      :url_variables, :custom_webhook_template, :custom_headers, :branch_filter_strategy,
      :push_events_branch_filter, :token_present, :signing_token_present, :organization_id,
      :log_successful_deliveries, :log_failed_deliveries
    )
  end
end
