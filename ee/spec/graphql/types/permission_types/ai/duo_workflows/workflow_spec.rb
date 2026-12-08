# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::PermissionTypes::Ai::DuoWorkflows::Workflow, feature_category: :duo_agent_platform do
  specify do
    expected_permissions = %i[
      read_duo_workflow
      update_duo_workflow
      delete_duo_workflow
      resume_duo_workflow
      restart_duo_workflow
      send_duo_workflow_message
    ]

    expected_permissions.each do |permission|
      expect(described_class).to have_graphql_field(permission)
    end
  end

  it 'skips granular token authorization because the parent authorizes' do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:skip_reason]).to eq('parent_authorizes')
    expect(directive.arguments[:parent_authorizes]).to eq(%w[read_duo_workflow])
  end
end
