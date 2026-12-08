# frozen_string_literal: true

class AddFactoryConsumerIdToAiFlowTriggers < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :ai_flow_triggers, :factory_consumer_id, :bigint
  end
end
