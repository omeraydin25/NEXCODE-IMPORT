# frozen_string_literal: true

class AddDeliveryToDuoWorkflowsEvents < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :duo_workflows_events, :delivery, :smallint
  end
end
