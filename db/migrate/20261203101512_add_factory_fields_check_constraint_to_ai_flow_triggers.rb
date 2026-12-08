# frozen_string_literal: true

class AddFactoryFieldsCheckConstraintToAiFlowTriggers < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  disable_ddl_transaction!

  CONSTRAINT_NAME = 'check_ai_flow_triggers_factory_fields_all_or_none'

  def up
    add_check_constraint :ai_flow_triggers,
      'num_nonnulls(factory_consumer_id, factory_key, factory_definition_version) IN (0, 3)', CONSTRAINT_NAME
  end

  def down
    remove_check_constraint :ai_flow_triggers, CONSTRAINT_NAME
  end
end
