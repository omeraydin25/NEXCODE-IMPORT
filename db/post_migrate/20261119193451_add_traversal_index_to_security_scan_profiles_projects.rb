# frozen_string_literal: true

class AddTraversalIndexToSecurityScanProfilesProjects < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!
  milestone '19.7'

  INDEX_NAME = 'idx_scan_profiles_projects_on_profile_traversal_unarchived'
  COLUMNS = %i[security_scan_profile_id traversal_ids project_id].freeze

  def up
    add_concurrent_index :security_scan_profiles_projects, COLUMNS, where: 'archived = false', name: INDEX_NAME
  end

  def down
    remove_concurrent_index_by_name :security_scan_profiles_projects, INDEX_NAME
  end
end
