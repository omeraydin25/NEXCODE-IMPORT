# frozen_string_literal: true

require 'spec_helper'
require_migration!

RSpec.describe AddMessagingAccessToAiToolRules, migration: :gitlab_main_org, feature_category: :ai_agents do
  let(:connection) { ActiveRecord::Base.connection }
  let(:organizations) { table(:organizations) }
  let(:namespaces) { table(:namespaces) }
  let(:ai_tool_rules) { table(:ai_tool_rules) }

  let!(:organization) { organizations.create!(name: 'Org', path: 'org') }
  let!(:namespace) do
    namespaces.create!(name: 'group', path: 'group', type: 'Group', organization_id: organization.id)
  end

  def constraint(name)
    connection.check_constraints(:ai_tool_rules).find { |c| c.name == name }
  end

  def validated?(name)
    connection.select_value(<<~SQL)
      SELECT convalidated FROM pg_constraint
      WHERE conname = #{connection.quote(name)} AND conrelid = 'ai_tool_rules'::regclass
    SQL
  end

  it 'adds the column and its constraints, and reverts cleanly' do
    reversible_migration do |migration|
      migration.before -> {
        expect(connection.column_exists?(:ai_tool_rules, :messaging_access)).to be(false)
        expect(constraint('chk_ai_tool_rules_messaging_access_enum')).to be_nil
        expect(constraint('chk_ai_tool_rules_has_access')).to be_nil
        expect(validated?('chk_ai_tool_rules_has_permission')).to be(true)
      }

      migration.after -> {
        column = connection.columns(:ai_tool_rules).find { |c| c.name == 'messaging_access' }

        expect(column).to have_attributes(sql_type: 'smallint', null: true, default: nil)
        expect(constraint('chk_ai_tool_rules_messaging_access_enum')).to be_present
        expect(constraint('chk_ai_tool_rules_has_access')).to be_present
        expect(constraint('chk_ai_tool_rules_has_permission')).to be_nil
        expect(validated?('chk_ai_tool_rules_has_access')).to be(false)
        expect(validated?('chk_ai_tool_rules_messaging_access_enum')).to be(true)
      }
    end
  end

  describe 'the stored values' do
    before do
      migrate!
    end

    it 'accepts allow, ask and deny' do
      [0, 1, 2].each do |value|
        expect do
          ai_tool_rules.create!(namespace_id: namespace.id, tool_name: "tool_#{value}", web_access: 0,
            messaging_access: value)
        end.not_to raise_error
      end
    end

    it 'rejects an unknown value' do
      expect do
        ai_tool_rules.create!(namespace_id: namespace.id, tool_name: 'tool', web_access: 0, messaging_access: 3)
      end.to raise_error(ActiveRecord::StatementInvalid, /chk_ai_tool_rules_messaging_access_enum/)
    end

    # New code can save a messaging-only rule before the post-deployment migration runs.
    it 'accepts a messaging-only rule' do
      expect { ai_tool_rules.create!(namespace_id: namespace.id, tool_name: 'tool', messaging_access: 2) }
        .not_to raise_error
    end

    it 'still rejects a new rule with no access set, before validation' do
      expect { ai_tool_rules.create!(namespace_id: namespace.id, tool_name: 'tool') }
        .to raise_error(ActiveRecord::StatementInvalid, /chk_ai_tool_rules_has_access/)
    end
  end
end
