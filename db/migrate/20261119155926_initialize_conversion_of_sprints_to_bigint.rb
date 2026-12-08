# frozen_string_literal: true

# No-op: sprints is converted by rebuilding the table instead, see
# https://gitlab.com/groups/gitlab-org/-/work_items/25037. Instances that ran this keep
# the column and trigger until the old table is dropped.
class InitializeConversionOfSprintsToBigint < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def up; end

  def down; end
end
