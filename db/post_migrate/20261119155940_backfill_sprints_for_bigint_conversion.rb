# frozen_string_literal: true

# No-op: sprints is converted by rebuilding the table instead, see
# https://gitlab.com/groups/gitlab-org/-/work_items/25037. The batched migration this
# queued is deleted by DeleteSprintsBigintConversionBackfill.
class BackfillSprintsForBigintConversion < Gitlab::Database::Migration[2.4]
  restrict_gitlab_migration gitlab_schema: :gitlab_main_org
  milestone '19.7'

  def up; end

  def down; end
end
