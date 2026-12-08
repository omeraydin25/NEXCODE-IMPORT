# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'MCP tool human descriptions', feature_category: :ai_agents do
  describe 'every listed tool declares a human description for the AI Catalog' do
    let(:listed_tools) { Mcp::Tools::Manager.new.tools.reject { |_name, tool| tool.try(:unlisted?) } }
    let(:max_length) { Ai::Catalog::ToolDescription::MAX_LENGTH }

    it 'has no listed tools missing a human description' do
      offenders = listed_tools.reject { |_name, tool| tool.human_description.present? }.keys

      expect(offenders).to be_empty,
        "Listed tools missing a human description: #{offenders}. Add `human_description:` to " \
          "register_version metadata (service classes) or a `desc` to the route (API routes)."
    end

    it 'has no human descriptions longer than the AI Catalog limit' do
      offenders = listed_tools.select { |_name, tool| tool.human_description.to_s.length > max_length }.keys

      expect(offenders).to be_empty,
        "Tools with a human description longer than #{max_length} characters: #{offenders}. " \
          "Shorten the description, which the AI Catalog shows as a tooltip."
    end
  end
end
