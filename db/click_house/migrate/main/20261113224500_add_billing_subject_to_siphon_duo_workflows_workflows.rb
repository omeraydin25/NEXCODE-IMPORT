# frozen_string_literal: true

class AddBillingSubjectToSiphonDuoWorkflowsWorkflows < ClickHouse::Migration
  def up
    execute <<~SQL
      ALTER TABLE siphon_duo_workflows_workflows ADD COLUMN IF NOT EXISTS billing_subject Int16 DEFAULT 0;
    SQL
  end

  def down
    execute <<~SQL
      ALTER TABLE siphon_duo_workflows_workflows DROP COLUMN IF EXISTS billing_subject;
    SQL
  end
end
