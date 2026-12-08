# frozen_string_literal: true

module Resolvers
  module Security
    class VulnerabilitiesResolvedBySourceResolver < VulnerabilitiesBaseResolver
      include Gitlab::Graphql::Authorize::AuthorizeResource

      type [::Types::Security::VulnerabilitiesResolvedBySourceType], null: true

      authorize :read_security_resource

      argument :start_date, GraphQL::Types::ISO8601Date,
        required: true,
        description: 'Start date of the time range (inclusive).'

      argument :end_date, GraphQL::Types::ISO8601Date,
        required: true,
        description: 'End date of the time range (inclusive).'

      def resolve(start_date:, end_date:)
        return unless Feature.enabled?(:security_dashboard_resolved_by_source_chart, object || current_user)

        authorize!(object) unless resolve_vulnerabilities_for_instance_security_dashboard?
        validate_advanced_vuln_management!
        validate_date_range!(start_date, end_date)

        ::Search::AdvancedFinders::Security::Vulnerability::ResolvedBySourceFinder
          .new(vulnerable, finder_params(start_date, end_date))
          .execute
      end

      private

      def finder_params(start_date, end_date)
        {
          created_after: start_date,
          created_before: end_date,
          project_id: context[:project_id],
          report_type: context[:report_type],
          security_project_tracked_context_id: context[:tracked_ref_ids]
        }.compact
      end

      def validate_date_range!(start_date, end_date)
        return unless start_date > end_date

        raise Gitlab::Graphql::Errors::ArgumentError, 'start date cannot be after end date'
      end
    end
  end
end
