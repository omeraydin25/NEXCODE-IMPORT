# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Ai::FlowTriggers::Delete, feature_category: :dap_triggers do
  include GraphqlHelpers

  subject(:mutation) { described_class }

  it { is_expected.to have_graphql_name('AiFlowTriggerDelete') }

  it { expect(described_class).to require_graphql_authorizations(:delete_ai_flow_trigger) }

  it { is_expected.to have_graphql_fields(:errors, :client_mutation_id) }

  it { is_expected.to have_graphql_arguments(:id, :client_mutation_id) }
end
