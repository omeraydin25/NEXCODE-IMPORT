# frozen_string_literal: true

class ReplacePackagesDependencyLinksUniqueIndex < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  disable_ddl_transaction!

  # package_id stays the leading column so the index keeps supporting the
  # fk_rails_96ef1c00d3 foreign key on package_id; project_id is appended for the
  # Cells unique-index rule and does not change uniqueness (package_id implies it).
  OLD_INDEX = 'idx_pkgs_dep_links_on_pkg_id_dependency_id_dependency_type'
  NEW_INDEX = 'idx_pkgs_dep_links_on_pkg_dep_type_and_project_id'

  def up
    add_concurrent_index :packages_dependency_links,
      [:package_id, :dependency_id, :dependency_type, :project_id],
      unique: true, name: NEW_INDEX

    remove_concurrent_index_by_name :packages_dependency_links, OLD_INDEX
  end

  def down
    add_concurrent_index :packages_dependency_links,
      [:package_id, :dependency_id, :dependency_type],
      unique: true, name: OLD_INDEX

    remove_concurrent_index_by_name :packages_dependency_links, NEW_INDEX
  end
end
