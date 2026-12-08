# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::PermissionTypes::Ai::Catalog::Item, feature_category: :ai_catalog_curation do
  specify do
    expected_permissions = %i[
      read_ai_catalog_item
      admin_ai_catalog_item
      report_ai_catalog_item
      force_hard_delete_ai_catalog_item
    ]

    expected_permissions.each do |permission|
      expect(described_class).to have_graphql_field(permission)
    end
  end

  it 'skips granular token authorization because the parent authorizes', :aggregate_failures do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:skip_reason]).to eq('parent_authorizes')
    expect(directive.arguments[:parent_authorizes]).to eq(%w[read_ai_catalog_item])
  end
end
