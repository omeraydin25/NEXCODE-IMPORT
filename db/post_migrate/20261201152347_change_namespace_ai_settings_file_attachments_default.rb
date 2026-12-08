# frozen_string_literal: true

class ChangeNamespaceAiSettingsFileAttachmentsDefault < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    change_column_default :namespace_ai_settings, :duo_workflow_file_attachments_enabled, from: false, to: true
  end
end
