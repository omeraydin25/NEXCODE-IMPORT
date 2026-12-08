# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Usage::Metrics::Instrumentations::CountProjectsWithSecurityAttributesMetric, feature_category: :security_asset_inventories do
  let_it_be(:group) { create(:group) }
  let_it_be(:category) { create(:security_category, namespace: group) }
  let_it_be(:project) { create(:project, namespace: group) }
  let_it_be(:other_project) { create(:project, namespace: group) }

  let(:expected_value) { 2 }
  let(:expected_query) do
    'SELECT COUNT(DISTINCT "project_to_security_attributes"."project_id") FROM "project_to_security_attributes"'
  end

  before do
    first_attribute, second_attribute, third_attribute = create_list(:security_attribute, 3,
      namespace: group, security_category: category)

    create(:project_to_security_attribute, project: project, security_attribute: first_attribute,
      traversal_ids: group.traversal_ids)
    create(:project_to_security_attribute, project: project, security_attribute: second_attribute,
      traversal_ids: group.traversal_ids)
    create(:project_to_security_attribute, project: other_project, security_attribute: first_attribute,
      traversal_ids: group.traversal_ids)
    create(:project_to_security_attribute, project: project, security_attribute: third_attribute,
      traversal_ids: group.traversal_ids)
  end

  it_behaves_like 'a correct instrumented metric value and query', { time_frame: 'all', data_source: 'database' }
end
