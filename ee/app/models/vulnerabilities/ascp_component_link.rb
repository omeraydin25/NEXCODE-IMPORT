# frozen_string_literal: true

module Vulnerabilities
  class AscpComponentLink < ::SecApplicationRecord
    self.table_name = 'vulnerability_finding_ascp_component_links'

    belongs_to :vulnerability_finding,
      class_name: 'Vulnerabilities::Finding',
      foreign_key: :vulnerability_occurrence_id,
      inverse_of: :ascp_component_link,
      optional: false
    belongs_to :ascp_component,
      class_name: 'Security::Ascp::Component',
      inverse_of: :vulnerability_finding_ascp_component_links,
      optional: false
    belongs_to :project, optional: false

    validates :vulnerability_occurrence_id, uniqueness: true

    scope :by_finding_ids, ->(finding_ids) { where(vulnerability_occurrence_id: finding_ids) }
    scope :with_component_details, -> do
      preload(ascp_component: [:project, { security_context: [:project, :guidelines] }])
    end

    # A component can have one security context per scan, so keep only the newest per finding.
    def self.security_contexts_by_finding_id(finding_ids)
      context_model = Security::Ascp::SecurityContext
      contexts = context_model.arel_table
      occurrence_id = arel_table[:vulnerability_occurrence_id]

      # rubocop:disable Database/AvoidUsingPluckWithoutLimit -- one row per finding id in the caller's batch
      by_finding_ids(finding_ids)
        .joins(ascp_component: :security_context)
        .order(occurrence_id, contexts[:id].desc)
        .pluck(
          Arel.sql("DISTINCT ON (#{quoted_table_name}.vulnerability_occurrence_id) " \
            "#{quoted_table_name}.vulnerability_occurrence_id"),
          contexts[:security_boundary],
          contexts[:authentication_model],
          contexts[:authorization_model],
          contexts[:data_sensitivity]
        )
        .to_h do |finding_id, security_boundary, authentication_model, authorization_model, data_sensitivity|
          [finding_id, {
            security_boundary: security_boundary,
            authentication_model: authentication_model&.downcase.presence_in(context_model::AUTHENTICATION_MODELS),
            authorization_model: authorization_model&.downcase.presence_in(context_model::AUTHORIZATION_MODELS),
            data_sensitivity: data_sensitivity&.downcase.presence_in(context_model::DATA_SENSITIVITIES)
          }.compact_blank]
        end
      # rubocop:enable Database/AvoidUsingPluckWithoutLimit
    end
  end
end
