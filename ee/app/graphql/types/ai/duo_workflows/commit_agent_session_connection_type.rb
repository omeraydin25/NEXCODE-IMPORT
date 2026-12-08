# frozen_string_literal: true

module Types
  module Ai
    module DuoWorkflows
      # Countable connection for the sessions linked to a commit. The items are
      # an in-memory, already authorized list, so `count` is free; the shared
      # `DuoWorkflowConnection` stays uncountable because its relations are
      # large and keyset-paginated.
      # rubocop:disable Graphql/AuthorizeTypes -- nodes are DuoWorkflow, authorized by that type
      class CommitAgentSessionConnectionType < ::Types::CountableConnectionType
        graphql_name 'CommitAgentSessionConnection'

        edge_type(::Types::Ai::DuoWorkflows::WorkflowType.edge_type)
      end
      # rubocop:enable Graphql/AuthorizeTypes
    end
  end
end
