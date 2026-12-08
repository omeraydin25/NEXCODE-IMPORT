# frozen_string_literal: true

module Resolvers
  module ArtifactRegistry
    # Artifact Registry answers 400 to `architecture` on another format, so only the RPM package
    # type mounts this resolver and the other formats never offer the argument.
    class RpmVersionsResolver < VersionsResolver
      type ::Types::ArtifactRegistry::VersionType.connection_type, null: true

      argument :architecture, GraphQL::Types::String,
        required: false,
        experiment: { milestone: '19.7' },
        validates: { format: { with: /\A[a-z0-9_]{1,32}\z/ }, allow_null: true },
        description: 'Return only versions built for the architecture, such as `x86_64` or `noarch`. ' \
          'Takes 1 to 32 characters of `a-z`, `0-9`, and `_`.'
    end
  end
end
