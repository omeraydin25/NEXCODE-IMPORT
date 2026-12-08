# frozen_string_literal: true

class AddBillingSubjectToDuoWorkflowsWorkflows < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :duo_workflows_workflows, :billing_subject, :integer, limit: 2, default: 0, null: false
  end
end
