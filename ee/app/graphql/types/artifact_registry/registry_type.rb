# frozen_string_literal: true

module Types
  module ArtifactRegistry
    class RegistryType < BaseObject
      # The flat schema namespace would otherwise derive `Registry`, which is too generic.
      graphql_name 'ArtifactRegistry'
      description 'Artifact Registry an organization is activated for.'

      authorize :read_artifact_registry

      # Reachable only through the organization field, which authorizes against the organization.
      authorize_granular_token skip_reason: :parent_authorizes

      # Artifact Registry's own UUID, not a GitLab global ID: BaseObject#id would try to
      # encode one for a value object that has none. `hash_key:` reads the member off the
      # Registry struct, which graphql-ruby resolves before it would reach BaseObject#id.
      field :id, GraphQL::Types::ID,
        null: false,
        hash_key: :ar_namespace_id,
        experiment: { milestone: '19.5' },
        description: "Artifact Registry's UUID for the namespace mapped to the organization. " \
          'Neither a GitLab namespace nor a GitLab global ID. Pass it as `resourceId` to ' \
          'the Artifact Registry role mutations. Present even when the status is `unknown`.'

      field :slug, GraphQL::Types::String,
        null: true,
        experiment: { milestone: '19.4' },
        description: "Registry slug, Artifact Registry's immutable identifier for the namespace. " \
          '`null` when the status is `unknown`.'

      field :status, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.4' },
        description: 'Status Artifact Registry returned, one of `active`, `suspended`, ' \
          '`limit_blocked`, `disabled`, `blocked`, `deleted`, or `purged`, or `unknown` when the mapped ' \
          'namespace did not resolve. Deliberately a string rather than an enum so a ' \
          'status Artifact Registry adds within its API version reaches the response ' \
          'instead of raising.'

      field :created_at, ::Types::TimeType,
        null: true,
        experiment: { milestone: '19.4' },
        description: 'Timestamp the registry was provisioned, presented as the active-since ' \
          'date. `null` when the status is `unknown`.'

      field :suspension_date, ::Types::DateType,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Date, in UTC, the registry becomes read-only because the subscription no longer ' \
          'includes Artifact Registry. `null` when no date is set, from that date on, or when the ' \
          '`artifact_registry_billing_state_driver` feature flag is disabled for the organization.'

      field :user_permissions, ::Types::PermissionTypes::ArtifactRegistry::Namespace,
        null: false,
        experiment: { milestone: '19.5' },
        description: 'Permissions Artifact Registry grants the current user on the namespace, read ' \
          'from the namespace details as the user when this field is selected. Advisory, because ' \
          'Artifact Registry authorizes every request on its own. Every permission is `false` when ' \
          'Artifact Registry returned no verdicts. The parent field returns `null` when the ' \
          '`artifact_registry_ui` feature flag is disabled, so this block is not reached.',
        resolver: ::Resolvers::ArtifactRegistry::NamespacePermissionsResolver

      field :statistics, ::Types::ArtifactRegistry::NamespaceStatisticsType,
        null: true,
        experiment: { milestone: '19.5' },
        description: 'Namespace-wide Artifact Registry statistics, read as the current user when ' \
          'this field is selected. `null` on any unresolved read, so an unavailable service or a ' \
          'drifted slug omits the figures rather than raising. The parent field returns `null` ' \
          'when the `artifact_registry_ui` feature flag is disabled, so this field is not reached.',
        resolver: ::Resolvers::ArtifactRegistry::NamespaceStatisticsResolver

      field :rpm_signing_keys, ::Types::ArtifactRegistry::RpmSigningKeyType.connection_type,
        null: true,
        experiment: { milestone: '19.7' },
        connection_extension: ::Gitlab::Graphql::Extensions::ExternallyPaginatedArrayExtension,
        max_page_size: ::ArtifactRegistry::PaginatesLists::MAX_PAGE_SIZE,
        description: 'RPM signing keys of the namespace, in name order, read as the current user. ' \
          'Returns `null` when the `artifact_registry_go_debian_rpm` feature flag is disabled, when the ' \
          'status is `unknown`, when Artifact Registry cannot resolve the namespace, or when Artifact Registry ' \
          'refuses the read. ' \
          'Can be selected once per query.',
        resolver: ::Resolvers::ArtifactRegistry::RpmSigningKeysResolver

      field :rpm_signing_key, ::Types::ArtifactRegistry::RpmSigningKeyType, # rubocop:disable GraphQL/ExtractType -- a key lookup beside its list, like package and packages, not a sub-object
        null: true,
        experiment: { milestone: '19.7' },
        description: 'RPM signing key of the namespace, read as the current user. ' \
          'Returns `null` when the `artifact_registry_go_debian_rpm` feature flag is disabled, when the ' \
          'status is `unknown`, when the ID is blank, `.`, `..`, or longer than 256 bytes, when Artifact ' \
          'Registry answers not found, or when Artifact Registry denies the current user access. Returns an ' \
          'error when Artifact Registry is unavailable, answers any other 4xx, or refuses the read because ' \
          'of the namespace state. ' \
          'Can be selected once per query.',
        resolver: ::Resolvers::ArtifactRegistry::RpmSigningKeyResolver

      field :debian_signing_keys, ::Types::ArtifactRegistry::DebianSigningKeyType.connection_type,
        null: true,
        experiment: { milestone: '19.7' },
        connection_extension: ::Gitlab::Graphql::Extensions::ExternallyPaginatedArrayExtension,
        max_page_size: ::ArtifactRegistry::PaginatesLists::MAX_PAGE_SIZE,
        description: 'Debian signing keys of the namespace, in name order, read as the current user. ' \
          'Returns `null` when the `artifact_registry_go_debian_rpm` feature flag is disabled, when the ' \
          'status is `unknown`, when Artifact Registry cannot resolve the namespace, and when Artifact ' \
          'Registry rejects the read: silently for a 401, 403, or 404, and alongside a top-level error ' \
          'for a 429, a 5xx, any other 4xx, or a 403 that names a namespace state. ' \
          'Can be selected once per query.',
        resolver: ::Resolvers::ArtifactRegistry::DebianSigningKeysResolver

      # @note Compares against the driver's UTC day, so the date clears on the day the driver can suspend.
      # @return [Date, nil]
      def suspension_date
        organization = object.organization
        date = organization.artifact_registry_namespace_mapping.suspension_date
        return unless date && date > Time.current.utc.to_date
        return unless Feature.enabled?(:artifact_registry_billing_state_driver, organization)

        date
      end
    end
  end
end
