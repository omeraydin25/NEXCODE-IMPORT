# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::PermissionTypes::Ai::Catalog::ItemConsumer, feature_category: :ai_catalog_curation do
  specify do
    expected_permissions = %i[
      read_ai_catalog_item_consumer
      admin_ai_catalog_item_consumer
      execute_ai_catalog_item
      read_ai_catalog_item_consumer_variable
    ]

    expected_permissions.each do |permission|
      expect(described_class).to have_graphql_field(permission)
    end
  end
end
