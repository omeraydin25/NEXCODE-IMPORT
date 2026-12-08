# frozen_string_literal: true

require 'spec_helper'
require_migration!

RSpec.describe ChangeNamespaceAiSettingsFileAttachmentsDefault, migration: :gitlab_main_org, feature_category: :chat_engine do
  let(:column) do
    -> {
      ActiveRecord::Base.connection.columns(:namespace_ai_settings)
        .find { |c| c.name == 'duo_workflow_file_attachments_enabled' }
    }
  end

  it 'changes the default from false to true' do
    reversible_migration do |migration|
      migration.before -> { expect(column.call.default).to eq('false') }
      migration.after -> { expect(column.call.default).to eq('true') }
    end
  end
end
