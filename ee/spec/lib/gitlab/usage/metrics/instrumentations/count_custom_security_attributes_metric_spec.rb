# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Usage::Metrics::Instrumentations::CountCustomSecurityAttributesMetric, feature_category: :security_asset_inventories do
  let(:expected_value) { 2 }
  let(:expected_query) do
    'SELECT COUNT("security_attributes"."id") FROM "security_attributes" ' \
      'WHERE "security_attributes"."deleted_at" IS NULL ' \
      'AND "security_attributes"."template_type" IS NULL'
  end

  before do
    create_list(:security_attribute, 2, template_type: nil)
    create(:security_attribute, :soft_deleted, template_type: nil)
    create(:security_attribute, template_type: :mission_critical)
  end

  it_behaves_like 'a correct instrumented metric value and query', { time_frame: 'all', data_source: 'database' }
end
