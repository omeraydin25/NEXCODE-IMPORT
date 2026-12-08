# frozen_string_literal: true

module Types
  module IncidentManagement
    class OncallRotationLengthInputType < BaseInputObject
      graphql_name 'OncallRotationLengthInputType'
      description 'The rotation length of the on-call rotation'

      argument :length, GraphQL::Types::Int,
        required: true,
        description: 'Rotation length of the on-call rotation. ' \
          'Must be at most one year: 8760 hours, 365 days, or 52 weeks.'

      argument :unit, Types::IncidentManagement::OncallRotationLengthUnitEnum,
        required: true,
        description: 'Unit of the rotation length of the on-call rotation.'
    end
  end
end
