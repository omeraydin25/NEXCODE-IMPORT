# frozen_string_literal: true

module Types
  module Geo
    class RegistryClassEnum < BaseEnum
      graphql_name 'GeoRegistryClass'
      description 'Geo registry class'

      # Example format:
      #  value "MERGE_REQUEST_DIFF_REGISTRY",
      #  value: "Geo::MergeRequestDiffRegistry",
      #  description: "Geo::MergeRequestDiffRegistry registry class"
      ::Geo::Secondary::RegistryConsistencyWorker::REGISTRY_CLASSES.each do |registry_class|
        next if registry_class.name == 'Geo::UploadRegistry'

        # Disabling RuboCop: `graphql_enum_key` adheres to the uppercase rule of Graphql/EnumValues.
        value registry_class.graphql_enum_key, # rubocop:disable Graphql/EnumValues
          value: registry_class.to_s,
          description: "#{registry_class} registry class"
      end

      # Declared explicitly so the deprecated value survives the removal of the legacy replicator.
      # The value itself is removed in https://gitlab.com/gitlab-org/gitlab/-/work_items/628556.
      value 'UPLOAD_REGISTRY',
        value: 'Geo::UploadRegistry',
        description: 'Geo::UploadRegistry registry class.',
        deprecated: {
          reason: 'Use the registry class for each upload type, such as `PROJECT_UPLOAD_REGISTRY`',
          milestone: '19.7'
        }
    end
  end
end
