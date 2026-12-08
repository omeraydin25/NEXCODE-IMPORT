# frozen_string_literal: true

module Gitlab
  module BackgroundMigration
    class RenameGranularScopePermissionDuoConversation < BatchedMigrationJob
      include Gitlab::Database::MigrationHelpers::GranularScopePermissions

      RENAMES = {
        'delete_conversation_thread' => 'delete_duo_conversation'
      }.freeze

      feature_category :permissions
    end
  end
end
