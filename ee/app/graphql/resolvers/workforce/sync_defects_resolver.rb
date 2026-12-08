# frozen_string_literal: true

module Resolvers
  module Workforce
    class SyncDefectsResolver < BaseResolver
      include Gitlab::Graphql::Authorize::AuthorizeResource

      authorizes_object!
      authorize :read_workforce_sync_defect

      type Types::Workforce::SyncDefectType.connection_type, null: true

      argument :subject_kind, Types::Workforce::SyncDefectSubjectKindEnum,
        required: false,
        description: 'Kind of record to return defects about.'

      alias_method :group, :object

      def resolve(subject_kind: nil)
        ::Workforce::SyncDefectsFinder.new(group, subject_kind: subject_kind).execute
      end
    end
  end
end
