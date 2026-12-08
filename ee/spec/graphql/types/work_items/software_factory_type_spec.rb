# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::WorkItems::SoftwareFactoryType, feature_category: :dap_triggers do
  specify { expect(described_class.graphql_name).to eq('WorkItemSoftwareFactory') }

  specify { expect(described_class).to have_graphql_fields(:can_send, :in_factory) }

  it 'allows tokens with the ai_workflows scope' do
    expect(described_class.authorization_scopes).to include(:ai_workflows)
  end
end
