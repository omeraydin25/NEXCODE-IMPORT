# frozen_string_literal: true

class AddAiAuditEventColumnsToProjectComplianceViolations < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  # @note AI audit events have no stable bigint id, so a violation raised from one points at it by
  #   the event's UUID, its time (the tables are partitioned by it) and its Duo workflow.
  def change
    add_column :project_compliance_violations, :workflow_id, :bigint, if_not_exists: true
    add_column :project_compliance_violations, :audit_event_created_at, :datetime_with_timezone, if_not_exists: true
    add_column :project_compliance_violations, :audit_event_cloud_id, :uuid, if_not_exists: true
  end
end
