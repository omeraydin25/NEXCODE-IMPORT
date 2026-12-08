# frozen_string_literal: true

module Types
  module Workforce
    class SyncDefectReasonEnum < BaseEnum
      graphql_name 'WorkforceSyncDefectReason'
      description 'Reason a record could not be processed cleanly by a workforce hierarchy sync.'

      DESCRIPTIONS = {
        missing_identifier: 'Record has no identifier.',
        duplicate_identifier: 'Identifier is used by more than one record.',
        duplicate_email: 'Email is used by more than one person.',
        missing_name: 'Record has no name.',
        value_too_long: 'Value is longer than the limit.',
        parent_not_found: 'Parent workforce unit is not in the report.',
        parent_cycle: 'Workforce unit is its own ancestor.',
        manager_not_found: 'Manager of the workforce unit is not in the report.',
        missing_unit: 'Person has no workforce unit.',
        unit_not_found: 'Workforce unit of the person is not in the report.'
      }.freeze

      ::Workforce::SyncDefect.reasons.each_key do |reason|
        value reason.upcase, value: reason, description: DESCRIPTIONS.fetch(reason.to_sym)
      end
    end
  end
end
