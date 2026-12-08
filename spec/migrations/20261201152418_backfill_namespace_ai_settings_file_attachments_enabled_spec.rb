# frozen_string_literal: true

require 'spec_helper'
require_migration!

RSpec.describe BackfillNamespaceAiSettingsFileAttachmentsEnabled,
  migration: :gitlab_main_org,
  feature_category: :chat_engine do
  let(:organizations) { table(:organizations) }
  let(:namespaces) { table(:namespaces) }
  let(:namespace_ai_settings) { table(:namespace_ai_settings, primary_key: :namespace_id) }
  let(:ai_settings) { table(:ai_settings) }

  let(:key) { 'duo_workflow_file_attachments_enabled' }
  let(:organization) { organizations.create!(name: 'org', path: 'org') }

  def create_group_setting(path, configured_at: {})
    group = namespaces.create!(name: path, path: path, type: 'Group', organization_id: organization.id)

    namespace_ai_settings.create!(
      namespace_id: group.id,
      duo_workflow_file_attachments_enabled: false,
      configured_at: configured_at
    )
  end

  def create_instance_setting(path, feature_settings)
    org = organizations.create!(name: path, path: path)

    ai_settings.create!(organization_id: org.id, feature_settings: feature_settings)
  end

  describe '#up' do
    it 'turns on group settings that only hold the old default', :aggregate_failures do
      untouched = create_group_setting('untouched')
      other_choices = create_group_setting('other', configured_at: { 'web_search_enabled' => '2026-11-01T00:00:00Z' })

      migrate!

      expect(untouched.reload.duo_workflow_file_attachments_enabled).to be(true)
      expect(other_choices.reload.duo_workflow_file_attachments_enabled).to be(true)
    end

    it 'keeps a group choice recorded in configured_at' do
      chosen = create_group_setting('chosen', configured_at: { key => '2026-11-20T00:00:00Z' })

      migrate!

      expect(chosen.reload.duo_workflow_file_attachments_enabled).to be(false)
    end

    it 'turns on instance settings that store false and leaves others alone', :aggregate_failures do
      stored_false = create_instance_setting('stored-false', { key => false, 'web_search_enabled' => false })
      no_key = create_instance_setting('no-key', { 'web_search_enabled' => true })

      migrate!

      expect(stored_false.reload.feature_settings).to eq(key => true, 'web_search_enabled' => false)
      expect(no_key.reload.feature_settings).to eq('web_search_enabled' => true)
    end
  end
end
