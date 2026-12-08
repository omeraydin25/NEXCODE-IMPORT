# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Security::Ascp::ScanType, feature_category: :static_application_security_testing do
  fields = %w[
    id scan_sequence commit_sha scan_type base_commit_sha base_scan created_at updated_at
  ].freeze

  specify { expect(described_class.graphql_name).to eq('AscpScan') }
  specify { expect(described_class).to require_graphql_authorizations(:read_ascp_scan) }

  it 'has expected fields' do
    expect(described_class).to have_graphql_fields(*fields)
  end

  it_behaves_like 'an ASCP type with field scopes', fields: fields

  it 'requires read_ascp_scan on the project from a granular token', :aggregate_failures do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:permissions]).to eq(%w[read_ascp_scan])
    expect(directive.arguments[:boundary_type]).to eq('project')
  end
end
