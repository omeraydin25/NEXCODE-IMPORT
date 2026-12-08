# frozen_string_literal: true

module Types
  module Workforce
    class SyncDefectSubjectKindEnum < BaseEnum
      graphql_name 'WorkforceSyncDefectSubjectKind'
      description 'Kind of record a workforce hierarchy sync defect is about.'

      DESCRIPTIONS = {
        person: 'Person.',
        workforce_unit: 'Workforce unit.',
        membership: 'Membership of a person in a workforce unit.'
      }.freeze

      ::Workforce::SyncDefect.subject_kinds.each_key do |kind|
        value kind.upcase, value: kind, description: DESCRIPTIONS.fetch(kind.to_sym)
      end
    end
  end
end
