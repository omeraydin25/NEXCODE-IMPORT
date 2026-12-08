# frozen_string_literal: true

class BackfillNamespaceAiSettingsFileAttachmentsEnabled < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  disable_ddl_transaction!
  restrict_gitlab_migration gitlab_schema: :gitlab_main_org

  BATCH_SIZE = 250
  KEY = 'duo_workflow_file_attachments_enabled'

  def up
    # Group choices recorded in configured_at are kept. Instance settings have no such
    # record, so an explicit false set through the API is also turned back on.
    define_batchable_model('namespace_ai_settings', primary_key: :namespace_id)
      .each_batch(of: BATCH_SIZE, column: :namespace_id) do |batch|
        batch
          .where(duo_workflow_file_attachments_enabled: false)
          .where('NOT jsonb_exists(configured_at, ?)', KEY)
          .update_all(duo_workflow_file_attachments_enabled: true)
      end

    define_batchable_model('ai_settings')
      .where("feature_settings -> ? = 'false'::jsonb", KEY)
      .update_all(["feature_settings = jsonb_set(feature_settings, ARRAY[?], 'true'::jsonb)", KEY])
  end

  def down
    # no-op: rows flipped here can't be told apart from rows that were already true
  end
end
