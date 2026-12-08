# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'MCP tool toolset declarations', feature_category: :ai_agents do
  describe 'toolset constants' do
    it 'has no overlap between ALWAYS_ON, DEFAULT, and OPT_IN', :aggregate_failures do
      always_on = Mcp::Tools::Toolsets::ALWAYS_ON
      default_ts = Mcp::Tools::Toolsets::DEFAULT
      opt_in = Mcp::Tools::Toolsets::OPT_IN

      expect(always_on & default_ts).to be_empty
      expect(always_on & opt_in).to be_empty
      expect(default_ts & opt_in).to be_empty
    end
  end

  describe 'every registered tool is reachable through a declared toolset' do
    let(:manager) { Mcp::Tools::Manager.new }

    it 'has no tools outside declared toolsets' do
      orphans = manager.tools.keys - manager.tools_in_toolsets(Mcp::Tools::Toolsets::ALL)

      expect(orphans).to be_empty,
        "Tools not reachable via any declared toolset: #{orphans}. Add `toolset:` to register_version " \
          "metadata (service classes) or route_setting :mcp (API routes)."
    end
  end

  describe 'the MCP server tools pages' do
    let(:docs_dir) { Rails.root.join('doc/user/model_context_protocol') }
    let(:sections) do
      docs_dir.glob('mcp_server_tools_*.md').flat_map do |path|
        toolset = path.basename('.md').to_s.delete_prefix('mcp_server_tools_')
        path.read.scan(/^## `(\w+)`$/).flatten.map { |name| [name, toolset] }
      end
    end

    it 'documents each tool on the page for its declared toolset', :aggregate_failures do
      Mcp::Tools::Manager.new.tools.slice(*sections.to_h.keys).each do |name, tool|
        expect(sections.to_h[name]).to eq(tool.toolset.to_s),
          "Document `#{name}` in mcp_server_tools_#{tool.toolset}.md."
      end
    end

    it 'lists each tool section under its toolset in the tools-by-toolset table' do
      table = docs_dir.join('mcp_server_tools.md').read[/^## Tools by toolset\n(.*)/m, 1]
      rows = table.scan(/^\| \[`(\w+)`\]\(\S+\) \| .+ \| (.+) \|$/).flat_map do |toolset, tools|
        tools.scan(/\[`(\w+)`\]\(mcp_server_tools_#{toolset}\.md#\1\)/).flatten.map { |name| [name, toolset] }
      end

      expect(rows).to match_array(sections)
    end
  end
end
