# frozen_string_literal: true

module Security
  module TriageCoverage
    module FlowStatuses
      FLOW_BY_TRIGGER = {
        sbom_ingested: -> { Ai::Catalog::FoundationalFlow.resolve_dependency_bump_v1 },
        sast_false_positive: -> { Ai::Catalog::FoundationalFlow.sast_fp_detection_v1 },
        sast_vulnerability_resolution: -> { Ai::Catalog::FoundationalFlow.resolve_sast_vulnerability_v1 },
        secret_detection_false_positive: -> { Ai::Catalog::FoundationalFlow.secrets_fp_detection_v1 },
        vulnerability_enrichment: -> { Ai::Catalog::FoundationalFlow.business_context_security_guidelines_experimental }
      }.freeze

      # Statuses for a root group that can't be resolved, such as a personal namespace.
      def self.unresolved
        FLOW_BY_TRIGGER.keys.index_with { |type| lookup_for(type) ? :flow_unavailable : :not_applicable }
      end

      # Until the flag is on, profiles don't run the Vulnerability Context flow, so coverage keeps
      # reporting it as not applicable.
      def self.lookup_for(trigger_type, root = nil)
        return if trigger_type == :vulnerability_enrichment &&
          ::Feature.disabled?(:vulnerability_context_profile_trigger, root)

        FLOW_BY_TRIGGER[trigger_type]
      end

      # Returns { root_group_id => { trigger_type => flow_status } }.
      def self.for_root_ids(root_ids)
        roots = Group.id_in(root_ids).includes(:namespace_settings)
        ::Gitlab::GroupPlansPreloader.new.preload(roots)
        enabled = enabled_references(root_ids)

        roots.to_h { |root| [root.id, statuses_for(root, enabled.fetch(root.id, []))] }
      end

      def self.enabled_references(root_ids)
        Ai::Catalog::EnabledFoundationalFlow.for_namespace(root_ids).includes(:catalog_item)
          .group_by(&:namespace_id)
          .transform_values do |records|
            records.filter_map { |r| r.catalog_item.foundational_flow_reference }
              .map { |reference| Ai::Catalog::FoundationalFlow.canonical_reference(reference) }
          end
      end

      def self.statuses_for(root, enabled)
        flows_enabled = root.duo_foundational_flows_enabled
        stage_available = flows_enabled && Gitlab::Llm::StageCheck.available?(root, :duo_workflow)

        FLOW_BY_TRIGGER.keys.index_with do |trigger_type|
          lookup = lookup_for(trigger_type, root)
          next :not_applicable unless lookup
          next :foundational_flows_disabled unless flows_enabled

          flow = lookup.call
          next :flow_unavailable unless stage_available && flow&.available_for?(root)

          enabled.include?(flow.foundational_flow_reference) ? :available : :flow_not_enabled
        end
      end

      private_class_method :lookup_for, :enabled_references, :statuses_for
    end
  end
end
