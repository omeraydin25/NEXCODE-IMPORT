# frozen_string_literal: true

module Types
  module Workforce
    # Authorized by the resolver, against the group.
    class SyncDefectType < BaseObject # rubocop:disable Graphql/AuthorizeTypes -- authorized in the resolver
      graphql_name 'WorkforceSyncDefect'
      description 'Record that the latest workforce hierarchy sync could not process cleanly.'

      authorize_granular_token permissions: :read_workforce_sync_defect, boundary: :group, boundary_type: :group

      field :id, ::Types::GlobalIDType[::Workforce::SyncDefect],
        null: false,
        description: 'Global ID of the defect.'

      field :subject_kind, Types::Workforce::SyncDefectSubjectKindEnum,
        null: false,
        description: 'Kind of record the defect is about.'

      field :reason, Types::Workforce::SyncDefectReasonEnum,
        null: false,
        description: 'Reason the record could not be processed cleanly.'

      field :external_xid, GraphQL::Types::String,
        null: true,
        description: 'Identifier of the record in the source report. ' \
          'For a membership, the identifier of the person.'

      field :related_xid, GraphQL::Types::String,
        null: true,
        description: 'Identifier of the workforce unit of a membership in the source report.'

      field :row_number, GraphQL::Types::Int,
        null: true,
        description: 'Position of the record in the source report, starting at 1.'

      field :created_at, ::Types::TimeType,
        null: false,
        description: 'Timestamp of when the sync recorded the defect.'
    end
  end
end
