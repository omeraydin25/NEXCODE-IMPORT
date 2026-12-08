# frozen_string_literal: true

class SkipUnchangedWorkItemDateSyncUpdates < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def up
    replace_sync_function(<<~SQL.chomp)
      issues.id = NEW.issue_id
        AND (issues.start_date IS DISTINCT FROM NEW.start_date
          OR issues.due_date IS DISTINCT FROM NEW.due_date)
    SQL
  end

  def down
    replace_sync_function('issues.id = NEW.issue_id')
  end

  private

  def replace_sync_function(condition)
    execute(<<~SQL)
      CREATE OR REPLACE FUNCTION sync_issues_dates_with_work_item_dates_sources() RETURNS trigger
          LANGUAGE plpgsql
          AS $$
      BEGIN
      UPDATE
        issues
      SET
        start_date = NEW.start_date,
        due_date = NEW.due_date
      WHERE
        #{condition};

      RETURN NULL;

      END
      $$;
    SQL
  end
end
