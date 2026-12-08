# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Ai::DuoWorkflows::ToolCallApprovalMatchType, feature_category: :duo_agent_platform do
  specify { expect(described_class.graphql_name).to eq('DuoWorkflowToolCallApprovalMatch') }
  specify { expect(described_class).to have_graphql_fields(:matched, :match_type, :matched_pattern) }

  it 'skips granular token authorization because the parent authorizes', :aggregate_failures do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:skip_reason]).to eq('parent_authorizes')
    expect(directive.arguments[:parent_authorizes]).to eq(%w[read_duo_workflow])
  end
end
