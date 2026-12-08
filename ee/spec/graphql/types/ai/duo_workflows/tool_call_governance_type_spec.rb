# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Ai::DuoWorkflows::ToolCallGovernanceType, feature_category: :duo_agent_platform do
  specify { expect(described_class.graphql_name).to eq('DuoWorkflowToolCallGovernance') }
  specify { expect(described_class).to have_graphql_fields(:permission, :governing_container_path, :message) }

  it 'skips granular token authorization because the parent authorizes', :aggregate_failures do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:skip_reason]).to eq('parent_authorizes')
    expect(directive.arguments[:parent_authorizes]).to eq(%w[read_duo_workflow])
  end
end
