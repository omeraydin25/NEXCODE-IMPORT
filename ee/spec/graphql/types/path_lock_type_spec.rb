# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['PathLock'], feature_category: :source_code_management do
  it { expect(described_class.graphql_name).to eq('PathLock') }

  it { expect(described_class).to require_graphql_authorizations(:read_path_locks) }

  it 'requires read_code on the project from a granular token', :aggregate_failures do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:permissions]).to eq(%w[read_code])
    expect(directive.arguments[:boundary_type]).to eq('project')
  end

  it 'has the expected fields' do
    expect(described_class).to have_graphql_fields(:id, :path, :user, :user_permissions, :created_at)
  end
end
