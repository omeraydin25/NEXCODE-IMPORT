# frozen_string_literal: true

module WorkItemPositionsHelpers
  def copy_work_item_positions_to_issues
    Issue.where_exists(WorkItems::Position.where('work_item_positions.work_item_id = issues.id')).update_all(<<~SQL)
      relative_position = (SELECT relative_position FROM work_item_positions WHERE work_item_id = issues.id)
    SQL
  end
end
