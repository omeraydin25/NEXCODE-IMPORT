# frozen_string_literal: true

module Types
  module ArtifactRegistry
    class VersionType < BaseObject
      graphql_name 'ArtifactRegistryVersion'
      description 'Version of a package in an Artifact Registry repository.'

      # Never evaluated: the repository field's `skip_type_authorization` empties this first, and a
      # bare version (no presenter) has no policy, so dropping the skip would raise rather than
      # authorize. Declared so the type still states what authorizes it.
      authorize :read_artifact_registry

      include ::ArtifactRegistry::ExposesElementId
      include ::ArtifactRegistry::ExposesPublishAttribution

      exposes_element_id noun: 'version', milestone: '19.4'
      exposes_publish_attribution noun: 'version', milestone: '19.4'

      # A version owns no group or project to scope a token against.
      authorize_granular_token skip_reason: :parent_authorizes

      field :version, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.4' },
        description: 'Version string of the package.'

      field :dist_tags, [GraphQL::Types::String],
        null: false,
        experiment: { milestone: '19.4' },
        description: 'Names of the npm dist-tags bound to the version, in ascending name order. ' \
          'Empty for non-npm versions.'

      field :zip_h1, GraphQL::Types::String,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Go module zip checksum in `go.sum` notation (`h1:<base64>`). Null for non-Go formats.'

      field :mod_h1, GraphQL::Types::String,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Go `go.mod` checksum in `go.sum` notation (`h1:<base64>`). Null for non-Go formats.'

      field :created_at, ::Types::TimeType,
        null: true,
        experiment: { milestone: '19.4' },
        description: 'Timestamp the version was published. Null when Artifact Registry stored none.'

      field :size_bytes, GraphQL::Types::BigInt,
        null: true,
        method: :size,
        experiment: { milestone: '19.4' },
        description: 'Stored size of the version in bytes. Null for a Maven version until ' \
          'Artifact Registry serializes the column, and on a remote repository.'

      field :suite, GraphQL::Types::String,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Debian suite that holds the version, such as `bookworm`. Null for non-Debian formats.'

      field :component, GraphQL::Types::String,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Debian component that holds the version, such as `main`. Null for non-Debian formats.'

      field :epoch, GraphQL::Types::Int,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'RPM epoch of the version. Null when the RPM package declares no epoch, and for non-RPM formats.'

      field :release, GraphQL::Types::String,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'RPM release of the version. Null for non-RPM formats.'

      field :architecture, GraphQL::Types::String,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Architecture the Debian or RPM version is built for. Null for other formats.'

      field :file_name, GraphQL::Types::String,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'File name of the package file the version is, a `.deb` or `.rpm`. Null for other formats.'

      field :summary, GraphQL::Types::String,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'One-line summary from the RPM header. Null for non-RPM formats.'

      field :sha256, GraphQL::Types::String,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'SHA-256 checksum of the package file. Null for other formats.'
    end
  end
end
