# frozen_string_literal: true

class AddMlCandidatesCreatedAtIdWithoutModelVersionIndex < Gitlab::Database::Migration[2.4]
  # Reversibility: tested with db:migrate:down and db:migrate:up locally; the output is in the MR description.
  disable_ddl_transaction!
  milestone '19.7'

  INDEX_NAME = 'index_ml_candidates_on_created_at_id_without_model_version'

  def up
    add_concurrent_index :ml_candidates, [:created_at, :id], where: 'model_version_id IS NULL', name: INDEX_NAME
  end

  def down
    remove_concurrent_index_by_name :ml_candidates, INDEX_NAME
  end
end
