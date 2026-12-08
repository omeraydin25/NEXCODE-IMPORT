# frozen_string_literal: true

class AddIndexOnAuditEventCloudIdToProjectComplianceViolations < Gitlab::Database::Migration[2.4]
  milestone '19.7'
  disable_ddl_transaction!

  TABLE_NAME = :project_compliance_violations
  INDEX_NAME = 'idx_project_compliance_violations_on_cloud_id_and_control_id'

  # @note Makes detection idempotent (one violation per AI audit event and control) and serves
  #   the lookup of an AI audit event's violations. No existing row sets audit_event_cloud_id.
  def up
    add_concurrent_index TABLE_NAME, [:audit_event_cloud_id, :compliance_requirements_control_id],
      unique: true, where: 'audit_event_cloud_id IS NOT NULL', name: INDEX_NAME
  end

  def down
    remove_concurrent_index_by_name TABLE_NAME, INDEX_NAME
  end
end
