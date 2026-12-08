# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['PendingProjectMember'], feature_category: :user_management do
  it { expect(described_class.graphql_name).to eq('PendingProjectMember') }

  it { expect(described_class).to require_graphql_authorizations(:read_project_member_invite) }

  it 'requires read_pending_member on the project from a granular token', :aggregate_failures do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:permissions]).to eq(%w[read_pending_member])
    expect(directive.arguments[:boundary_type]).to eq('project')
  end
end
