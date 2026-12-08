# frozen_string_literal: true

module Security
  module AnalyzersStatus
    class ProfileBasedUpdateService < BaseUpdateService
      private

      def supported?
        return true if PROFILE_UPDATE_TYPES.include?(analyzer_type)

        # Only an aggregated type whose profiles allow pipeline triggers can have a profile-set pipeline-based row.
        TYPE_MAPPINGS.key?(analyzer_type) &&
          Security::ScanProfileTrigger::ALLOWED_TRIGGER_TYPES_BY_SCAN_TYPE.fetch(analyzer_type.to_s, [])
            .intersect?(Security::ScanProfileTrigger::PIPELINE_RELATED_TRIGGER_TYPE)
      end

      def analyzers_statuses
        @analyzers_statuses ||= projects.each_with_object({}) do |project, memo|
          existing_status = find_existing_status(project)
          next if existing_status&.build_id.present? # Pipeline-based value. Don't override with profile-based value.

          new_status = has_applicable_profile?(project, required_trigger_types) ? :success : :not_configured
          next if existing_status.nil? && new_status == :not_configured
          next if existing_status&.status&.to_sym == new_status

          status_hash = build_analyzer_status_hash(project, status_type, new_status)
          aggregated_status = build_aggregated_type_status(project, status_type, status_hash)

          memo[project] = { status_type => status_hash }.tap do |hash|
            hash[aggregated_status[:analyzer_type]] = aggregated_status if aggregated_status
          end
        end
      end

      # @return [Symbol]
      def status_type
        TYPE_MAPPINGS.dig(analyzer_type, :pipeline_type) || analyzer_type
      end

      # @note Aggregated types also have a setting row, so only pipeline triggers drive the pipeline-based row.
      # @return [Array<String>, nil]
      def required_trigger_types
        Security::ScanProfileTrigger::PIPELINE_RELATED_TRIGGER_TYPE if TYPE_MAPPINGS.key?(analyzer_type)
      end

      def find_existing_status(project)
        project.analyzer_statuses.find { |s| s.analyzer_type.to_sym == status_type }
      end
    end
  end
end
