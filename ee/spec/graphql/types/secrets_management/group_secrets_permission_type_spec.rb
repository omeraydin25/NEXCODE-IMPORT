# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['GroupSecretsPermission'], feature_category: :secrets_management do
  it 'requires read_secrets_permission on the group from a granular token', :aggregate_failures do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:permissions]).to eq(%w[read_secrets_permission])
    expect(directive.arguments[:boundary]).to eq('resource')
    expect(directive.arguments[:boundary_type]).to eq('group')
  end
end
