# frozen_string_literal: true

module ArtifactRegistry
  # Value object for one billable component record returned by the AR GitLab API
  # (GET /api/gitlab/v1/billing/component_records).
  class ComponentRecord < ValueObject
    include TimeCoercion

    expose_attribute :event_id, :event_type, :feature_qualified_name, :unit_of_measure, :quantity, :namespace_id,
      :billing_entity_type, :billing_entity_id

    # @return [DateTime, nil]
    def usage_at
      parse_time(@attributes['usage_at'])
    end

    # @return [DateTime, nil]
    def period_start
      parse_time(@attributes['period_start'])
    end
  end
end
