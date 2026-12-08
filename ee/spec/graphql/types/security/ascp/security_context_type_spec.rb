# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Security::Ascp::SecurityContextType, feature_category: :static_application_security_testing do
  fields = %w[
    id summary authentication_model authorization_model data_sensitivity scan security_guidelines security_boundary
  ].freeze

  specify { expect(described_class.graphql_name).to eq('AscpSecurityContext') }
  specify { expect(described_class).to require_graphql_authorizations(:read_ascp_security_context) }

  it 'has the expected fields' do
    expect(described_class).to have_graphql_fields(*fields)
  end

  it_behaves_like 'an ASCP type with field scopes', fields: fields

  it 'requires read_ascp_security_context on the project from a granular token', :aggregate_failures do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:permissions]).to eq(%w[read_ascp_security_context])
    expect(directive.arguments[:boundary_type]).to eq('project')
  end
end
