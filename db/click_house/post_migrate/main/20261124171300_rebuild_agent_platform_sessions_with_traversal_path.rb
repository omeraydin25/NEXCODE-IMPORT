# frozen_string_literal: true

# No-op: ClickHouse 26.7+ rejects the table this migration created. Version 20261203102740 replaces it.
# See https://gitlab.com/gitlab-org/gitlab/-/work_items/644459
class RebuildAgentPlatformSessionsWithTraversalPath < ClickHouse::Migration
  def up
    # no-op
  end

  def down
    # no-op
  end
end
