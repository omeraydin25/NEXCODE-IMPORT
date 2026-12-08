# frozen_string_literal: true

require 'spec_helper'
require_migration!

RSpec.describe ValidateAiToolRulesHasAccessConstraint, migration: :gitlab_main_org, feature_category: :ai_agents do
  let(:connection) { ActiveRecord::Base.connection }

  def validated?
    connection.select_value(<<~SQL)
      SELECT convalidated FROM pg_constraint
      WHERE conname = 'chk_ai_tool_rules_has_access' AND conrelid = 'ai_tool_rules'::regclass
    SQL
  end

  # The down is a no-op, so restore the state the regular migration leaves behind.
  before do
    connection.execute(<<~SQL)
      ALTER TABLE ai_tool_rules DROP CONSTRAINT chk_ai_tool_rules_has_access;
      ALTER TABLE ai_tool_rules ADD CONSTRAINT chk_ai_tool_rules_has_access CHECK (
        web_access IS NOT NULL OR local_access IS NOT NULL OR background_access IS NOT NULL
        OR messaging_access IS NOT NULL
      ) NOT VALID;
    SQL
  end

  it 'validates the presence check' do
    expect(validated?).to be(false)

    migrate!

    expect(validated?).to be(true)
  end
end
