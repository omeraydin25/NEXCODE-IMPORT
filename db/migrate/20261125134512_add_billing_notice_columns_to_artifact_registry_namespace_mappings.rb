# frozen_string_literal: true

class AddBillingNoticeColumnsToArtifactRegistryNamespaceMappings < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :artifact_registry_namespace_mappings, :suspension_date, :date
    add_column :artifact_registry_namespace_mappings, :lapse_notice_sent_at, :datetime_with_timezone
    add_column :artifact_registry_namespace_mappings, :suspension_notice_sent_at, :datetime_with_timezone
  end
end
