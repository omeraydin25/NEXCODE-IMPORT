# frozen_string_literal: true

require 'spec_helper'
require_migration!

RSpec.describe RemoveMessagingOnlyAiToolRulesOnRollback, migration: :gitlab_main_org, feature_category: :ai_agents do
  let(:organizations) { table(:organizations) }
  let(:namespaces) { table(:namespaces) }
  let(:ai_tool_rules) { table(:ai_tool_rules) }

  let!(:organization) { organizations.create!(name: 'Org', path: 'org') }
  let!(:namespace) do
    namespaces.create!(name: 'group', path: 'group', type: 'Group', organization_id: organization.id)
  end

  describe '#up' do
    it 'changes no rows' do
      rule = ai_tool_rules.create!(namespace_id: namespace.id, tool_name: 'messaging_only', messaging_access: 2)

      expect { migrate! }.not_to change { ai_tool_rules.count }
      expect(rule.reload.messaging_access).to eq(2)
    end
  end

  describe '#down' do
    it 'deletes rules that set only messaging_access and keeps the rest', :aggregate_failures do
      stub_const("#{described_class}::BATCH_SIZE", 2)
      migrate!

      messaging_only = Array.new(3) do |i|
        ai_tool_rules.create!(namespace_id: namespace.id, tool_name: "messaging_only_#{i}", messaging_access: i)
      end
      web_only_legacy = ai_tool_rules.create!(namespace_id: namespace.id, tool_name: 'web_only_legacy', web_access: 0)
      kept = %i[web_access local_access background_access].map do |column|
        ai_tool_rules.create!(namespace_id: namespace.id, tool_name: "#{column}_rule", column => 0,
          messaging_access: 2)
      end

      schema_migrate_down!

      expect(ai_tool_rules.where(id: messaging_only.map(&:id))).to be_empty
      expect(ai_tool_rules.where(id: kept.map(&:id)).count).to eq(3)
      expect(ai_tool_rules.exists?(web_only_legacy.id)).to be(true)
    end
  end
end
