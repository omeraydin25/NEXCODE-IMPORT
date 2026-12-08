# frozen_string_literal: true

class AddAuditEventSourceConstraintsToProjectComplianceViolations < Gitlab::Database::Migration[2.4]
  milestone '19.7'
  disable_ddl_transaction!

  TABLE_NAME = :project_compliance_violations
  SOURCE_CONSTRAINT = 'check_project_compliance_violations_one_audit_event_source'
  CLOUD_EVENT_CONSTRAINT = 'check_project_compliance_violations_cloud_event_has_created_at'
  AI_EVENT_CONSTRAINT = 'check_project_compliance_violations_ai_event_has_cloud_id'
  AI_AUDIT_EVENTS_TABLE = 4 # ComplianceViolation.audit_event_table_names[:ai_audit_events]

  # @note The table is small, so the constraints are validated here. Existing rows all set
  #   audit_event_id, a regular audit event table, and none of the new columns, so they satisfy them.
  def up
    add_multi_column_not_null_constraint(
      TABLE_NAME,
      :audit_event_id,
      :audit_event_cloud_id,
      constraint_name: SOURCE_CONSTRAINT
    )

    add_check_constraint(
      TABLE_NAME,
      '(audit_event_cloud_id IS NULL) = (audit_event_created_at IS NULL)',
      CLOUD_EVENT_CONSTRAINT
    )

    add_check_constraint(
      TABLE_NAME,
      "(audit_event_table_name = #{AI_AUDIT_EVENTS_TABLE}) = (audit_event_cloud_id IS NOT NULL)",
      AI_EVENT_CONSTRAINT
    )
  end

  def down
    remove_check_constraint TABLE_NAME, AI_EVENT_CONSTRAINT
    remove_check_constraint TABLE_NAME, CLOUD_EVENT_CONSTRAINT
    remove_multi_column_not_null_constraint(
      TABLE_NAME,
      :audit_event_id,
      :audit_event_cloud_id,
      constraint_name: SOURCE_CONSTRAINT
    )
  end
end
