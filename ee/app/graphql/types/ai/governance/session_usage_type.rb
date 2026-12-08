# frozen_string_literal: true

module Types
  module Ai
    module Governance
      # Reachable only through AiGovernanceSession, whose parent field authorizes.
      class SessionUsageType < BaseObject # rubocop:disable Graphql/AuthorizeTypes -- parent field authorizes
        graphql_name 'AiGovernanceSessionUsage'
        description 'GitLab Credits used by an AI governance session, as synced from billing.'

        authorize_granular_token skip_reason: :parent_authorizes

        field :status, ::Types::Ai::Governance::SessionUsageStatusEnum,
          null: false,
          description: 'Whether usage is available for the session.'

        field :unavailable_reason, ::Types::Ai::Governance::SessionUsageUnavailableReasonEnum,
          null: true,
          description: 'Why usage is unavailable. Null unless `status` is `UNAVAILABLE`.'

        field :credits, GraphQL::Types::Float,
          null: true,
          description: 'GitLab Credits used by the session. Null unless `status` is `AVAILABLE`.'

        field :primary_model, GraphQL::Types::String,
          null: true,
          description: 'Model billing reported for the session. Null when billing reported none.'

        field :updated_at, ::Types::TimeType,
          null: true,
          description: 'Timestamp of the latest billing update for the session.'
      end
    end
  end
end
