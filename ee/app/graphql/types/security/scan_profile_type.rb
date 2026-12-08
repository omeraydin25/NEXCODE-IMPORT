# frozen_string_literal: true

module Types
  module Security
    # rubocop:disable Graphql/AuthorizeTypes -- Authorization occurs at parent level
    class ScanProfileType < BaseObject
      graphql_name 'ScanProfileType'
      description 'A scan profile.'

      # A GitLab default preset from Query.securityScanProfile has no namespace, so it is
      # checked on the instance.
      authorize_granular_token permissions: :read_security_scan_profiles,
        boundaries: [
          { boundary: :namespace, boundary_type: :group },
          { boundary: :instance, boundary_type: :instance }
        ]

      REMEDIATION_TRIGGER_TYPE = 'sbom_ingested'

      def self.authorization_scopes
        super + [:ai_workflows]
      end

      field :created_at,
        type: GraphQL::Types::ISO8601DateTime,
        null: false,
        description: 'Timestamp of when the scan profile was created.',
        scopes: [:api, :read_api, :ai_workflows]

      field :description,
        type: GraphQL::Types::String,
        null: false,
        description: 'Description of the security scan profile.',
        scopes: [:api, :read_api, :ai_workflows]

      field :gitlab_recommended,
        type: GraphQL::Types::Boolean,
        null: false,
        description: 'Indicates whether the scan profile is a default profile.',
        scopes: [:api, :read_api, :ai_workflows]

      field :id,
        type: ::Types::GlobalIDType[::Security::ScanProfile],
        null: true,
        resolver_method: :resolve_id,
        description: 'Global ID of the security scan profile.',
        scopes: [:api, :read_api, :ai_workflows]

      field :name,
        type: GraphQL::Types::String,
        null: false,
        description: 'Name of the security scan profile.',
        scopes: [:api, :read_api, :ai_workflows]

      field :scan_type,
        type: Types::Security::ScanProfileTypeEnum,
        null: false,
        description: 'Scan profile type.',
        scopes: [:api, :read_api, :ai_workflows]

      field :triggers,
        type: [Types::Security::ScanProfileTriggerTypeEnum],
        null: false,
        description: 'Trigger types for the scan profile.',
        experiment: { milestone: '18.10' },
        scopes: [:api, :read_api, :ai_workflows]

      field :updated_at,
        type: GraphQL::Types::ISO8601DateTime,
        null: false,
        description: 'Timestamp of when the scan profile was last updated.',
        scopes: [:api, :read_api, :ai_workflows]

      field :configuration, GraphQL::Types::JSON, # rubocop:disable Graphql/JSONType -- Schema and structure have not been decided yet.
        null: false,
        description: 'Configuration object of the scan profile.',
        experiment: { milestone: '19.2' },
        scopes: [:api, :read_api, :ai_workflows]

      field :trigger_settings, [::Types::Security::ScanProfiles::TriggerSettingType],
        null: false,
        description: 'Trigger settings, including effective configuration, for the scan profile.',
        experiment: { milestone: '19.3' },
        scopes: [:api, :read_api, :ai_workflows], method: :scan_profile_triggers

      field :project_count, GraphQL::Types::Int,
        null: false,
        experiment: { milestone: '19.5' },
        description: 'Number of projects the scan profile is attached to, excluding archived projects.',
        scopes: [:api, :read_api, :ai_workflows]

      # rubocop:disable GraphQL/ExtractType -- two sibling counts don't warrant a wrapper type,
      # and the frontend already consumes `projectCount`.
      field :project_count_in_namespace, GraphQL::Types::Int,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Number of projects in the requested group and its descendants that the scan profile ' \
          'is attached to, excluding archived projects. Returns `null` when the scan profile is not ' \
          'requested through a group, or when the `scan_profile_namespace_project_counts` feature flag ' \
          'is disabled.',
        scopes: [:api, :read_api, :ai_workflows]
      # rubocop:enable GraphQL/ExtractType

      def resolve_id
        object.persisted? ? object.to_global_id : ::Gitlab::GlobalId.build(object, id: object.preset_key)
      end

      def triggers
        object.scan_profile_triggers.map(&:trigger_type)
      end

      def configuration
        return {} unless object.scan_profile_triggers.any? { |t| t.trigger_type == REMEDIATION_TRIGGER_TYPE }

        object.effective_configuration_for(REMEDIATION_TRIGGER_TYPE)
      end

      def project_count
        return 0 unless object.persisted?

        ::BatchLoader::GraphQL.for(object.id).batch(default_value: 0) do |ids, loader|
          counts = ::Security::ScanProfile.project_counts_by_id(ids)
          counts.each { |id, count| loader.call(id, count) }
        end
      end

      def project_count_in_namespace
        namespace = context[:scan_profile_namespace]
        return unless namespace
        return 0 unless object.persisted?

        batch_count_within(namespace)
      end

      private

      # @note Keyed on the namespace as well as the profile, so a query spanning two groups
      #   does not collapse their counts into one another.
      def batch_count_within(namespace)
        ::BatchLoader::GraphQL.for([namespace, object.id]).batch(default_value: 0) do |keys, loader|
          keys.group_by(&:first).each do |batch_namespace, namespace_keys|
            counts = ::Security::ScanProfile.project_counts_within(batch_namespace, namespace_keys.map(&:last))

            counts.each { |id, count| loader.call([batch_namespace, id], count) }
          end
        end
      end
    end
    # rubocop:enable Graphql/AuthorizeTypes
  end
end
