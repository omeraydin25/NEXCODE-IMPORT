# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Ai::DuoWorkflows::WorkflowEventType, feature_category: :duo_agent_platform do
  include GraphqlHelpers

  specify { expect(described_class.graphql_name).to eq('DuoWorkflowEvent') }
  specify { expect(described_class).to require_graphql_authorizations(:read_duo_workflow_event) }

  it { expect(described_class).to have_graphql_field(:duo_messages) }
  it { expect(described_class).to have_graphql_field(:messages) }
  it { expect(described_class).to have_graphql_field(:last_duo_message) }
  it { expect(described_class).to have_graphql_field(:latest_todo_duo_message) }

  describe 'messages field' do
    subject(:field) { described_class.fields['messages'] }

    it 'is a connection of DuoMessage' do
      expect(field).to have_nullable_graphql_type(Types::Ai::DuoWorkflows::DuoMessageType.connection_type)
    end

    it 'takes an optional list of kinds, a search term and an opt-in for pending requests' do
      expect(field).to have_graphql_arguments(:kinds, :search, :include_pending_requests, :after, :before, :first,
        :last)
      expect(field.arguments['kinds'].type.to_type_signature).to eq('[DuoMessageKind!]')
      expect(field.arguments['search'].type.to_type_signature).to eq('String')
      expect(field.arguments['includePendingRequests'].type.to_type_signature).to eq('Boolean')
      expect(field.arguments['includePendingRequests'].default_value).to be(false)
    end
  end
end
