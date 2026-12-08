# frozen_string_literal: true

class ChangeProjectComplianceViolationsAuditEventIdNull < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  # @note Violations raised from AI audit events reference the event by audit_event_cloud_id instead.
  #   Rolling back fails while such violations exist, which is safer than deleting compliance records.
  def change
    change_column_null :project_compliance_violations, :audit_event_id, true
  end
end
