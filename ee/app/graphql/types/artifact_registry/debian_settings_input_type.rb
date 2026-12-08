# frozen_string_literal: true

module Types
  module ArtifactRegistry
    class DebianSettingsInputType < BaseInputObject
      graphql_name 'ArtifactRegistryDebianSettingsInput'
      description 'Writable signing key of a Debian Artifact Registry repository.'

      argument :signing_key_id, GraphQL::Types::ID, # rubocop:disable Graphql/IDType -- AR-native ID, not a GitLab global ID
        required: false,
        validates: { allow_null: false },
        experiment: { milestone: '19.7' },
        description: 'ID of the signing key that signs the repository, in Artifact Registry. Not a GitLab ' \
          'global ID. Omit `debianSettings` to select the namespace default key.'

      # @note An empty object is refused rather than forwarded, as in RpmSettingsInputType.
      def prepare
        to_h.tap do |settings|
          raise GraphQL::ExecutionError, 'debianSettings must carry at least one field' if settings.empty?
        end
      end
    end
  end
end
