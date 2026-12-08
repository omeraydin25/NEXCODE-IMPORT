# frozen_string_literal: true

class AddRoutesRootPathClaimsIndex < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!
  milestone '19.7'

  INDEX_NAME = 'index_routes_on_id_for_root_paths'
  # Must stay character for character identical to the predicate in
  # Route.cells_claims_scope, or the planner cannot match the two and the claims
  # verification sweep falls back to a filtered walk of routes_pkey.
  CONDITION = "path ~ '^(o/[^/]+/)?[^/]+$'"

  def up
    # rubocop:disable Migration/PreventIndexCreation -- https://gitlab.com/gitlab-org/database-team/team-tasks/-/work_items/697
    add_concurrent_index :routes, :id, where: CONDITION, name: INDEX_NAME
    # rubocop:enable Migration/PreventIndexCreation
  end

  def down
    remove_concurrent_index_by_name :routes, INDEX_NAME
  end
end
