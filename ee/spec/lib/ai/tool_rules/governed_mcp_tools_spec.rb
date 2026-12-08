# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::ToolRules::GovernedMcpTools, feature_category: :duo_agent_platform do
  let_it_be(:namespace) { create(:group) }

  # Covers each annotation shape plus one catalog twin, one alias spelling and one
  # unlisted tool, so the skip rules and the derivation ladder are exercised together.
  let(:served_tools) do
    {
      'search' => tool_double({ readOnlyHint: true }),
      'save_work_item' => tool_double({ readOnlyHint: false, destructiveHint: false }),
      'manage_pipeline' => tool_double({ readOnlyHint: false, destructiveHint: true }),
      'mystery_tool' => tool_double,
      'confused_tool' => tool_double({ readOnlyHint: true, destructiveHint: true }),
      'get_merge_request' => tool_double({ readOnlyHint: true }),
      'get_workitem_notes' => tool_double({ readOnlyHint: true }),
      'run_asc_scan' => tool_double({ readOnlyHint: false, destructiveHint: false }),
      'set_form_permissions' => tool_double({ readOnlyHint: false, destructiveHint: false }),
      'hidden_tool' => tool_double({ readOnlyHint: true }, unlisted: true)
    }
  end

  let(:user_tools) { { 'get_orbit_context' => tool_double({ readOnlyHint: true }) } }

  let(:tool_aliases) do
    {
      'search' => ['gitlab_search'],
      'save_work_item' => %w[create_work_item update_work_item],
      'get_workitem_notes' => ['get_work_item_notes'],
      'run_asc_scan' => ['ascp_create_scan']
    }
  end

  def tool_double(annotations = {}, unlisted: false)
    instance_double(Mcp::Tools::Base::BaseService, annotations: annotations, unlisted?: unlisted)
  end

  before do
    manager = instance_double(::Mcp::Tools::Manager, list_tools: served_tools, governable_user_tools: user_tools)
    allow(manager).to receive(:aliases_for) { |name| tool_aliases.fetch(name, []) }
    allow(::Mcp::Tools::Manager).to receive(:new).and_return(manager)
  end

  describe '.for' do
    subject(:catalog) { described_class.for(namespace) }

    context 'when the namespace is nil' do
      it 'is empty' do
        expect(described_class.for(nil)).to be_empty
      end
    end

    it 'derives the action type from each tool\'s own annotations' do
      expect(catalog.action_type_for('search')).to eq(:read)
      expect(catalog.action_type_for('save_work_item')).to eq(:write)
      expect(catalog.action_type_for('manage_pipeline')).to eq(:destroy)
    end

    it 'treats a tool declaring no annotations as the most restrictive class' do
      expect(catalog.action_type_for('mystery_tool')).to eq(:destroy)
    end

    # Contradictory, but nothing stops a tool declaring both.
    it 'treats a tool declaring both hints as destructive' do
      expect(catalog.action_type_for('confused_tool')).to eq(:destroy)
    end

    it 'keeps unlisted tools governed, because they are hidden from tools/list but stay callable' do
      expect(catalog.action_type_for('hidden_tool')).to eq(:read)
      expect(catalog.rulable_names).to include('hidden_tool')
    end

    describe '#rulable_names' do
      it 'covers only capabilities with no catalog twin' do
        expect(catalog.rulable_names).to contain_exactly(
          'search', 'manage_pipeline', 'mystery_tool', 'confused_tool',
          'run_asc_scan', 'set_form_permissions', 'hidden_tool', 'get_orbit_context'
        )
      end

      it 'excludes a served name that is itself a governed catalog tool' do
        expect(catalog.rulable_names).not_to include('get_merge_request')
      end

      it 'excludes a served name that aliases a catalog capability' do
        expect(catalog.rulable_names).not_to include('get_workitem_notes', 'save_work_item')
      end

      it 'governs per-user tools that tools/list builds only with a request context' do
        expect(catalog.action_type_for('get_orbit_context')).to eq(:read)
        expect(catalog.rulable_names).to include('get_orbit_context')
      end

      it 'keeps a tool whose only alias is a rename rather than a catalog name' do
        expect(catalog.rulable_names).to include('search')
      end

      # Both names are mapped but uncataloged, so no rule can be written against them.
      # Treating either as a catalog twin would leave the MCP tool with no reachable rule.
      it 'keeps a tool whose only alias is a mapped but uncataloged name' do
        expect(catalog.rulable_names).to include('run_asc_scan')
      end

      it 'keeps a tool named after a mapped but uncataloged tool' do
        expect(catalog.rulable_names).to include('set_form_permissions')
      end
    end

    describe '#spellings_for' do
      it 'prefixes an MCP-only tool with the server name' do
        expect(catalog.spellings_for('search')).to contain_exactly('gitlab_search')
      end

      it 'reaches the MCP transport of a catalog tool served under the same name' do
        expect(catalog.spellings_for('get_merge_request')).to contain_exactly('gitlab_get_merge_request')
      end

      it 'reaches the MCP spelling of an aliased catalog capability' do
        expect(catalog.spellings_for('get_work_item_notes'))
          .to contain_exactly('gitlab_get_workitem_notes')
      end

      it 'reaches one MCP tool from every catalog capability it answers for' do
        expect(catalog.spellings_for('create_work_item')).to contain_exactly('gitlab_save_work_item')
        expect(catalog.spellings_for('update_work_item')).to contain_exactly('gitlab_save_work_item')
      end

      it 'returns nothing for a governed name the MCP server does not serve' do
        expect(catalog.spellings_for('run_command')).to be_empty
      end
    end

    describe '#rule_for_spelling' do
      it 'resolves the prefixed spelling of an MCP-only tool to its own rule' do
        expect(catalog.rule_for_spelling('gitlab_search')).to eq('search')
      end

      it 'resolves a catalog tool served under the same name' do
        expect(catalog.rule_for_spelling('gitlab_get_merge_request')).to eq('get_merge_request')
      end

      it 'resolves an aliased tool to the catalog rule that governs it' do
        expect(catalog.rule_for_spelling('gitlab_get_workitem_notes')).to eq('get_work_item_notes')
      end

      it 'returns nil for a tool that several catalog rules govern' do
        expect(catalog.rule_for_spelling('gitlab_save_work_item')).to be_nil
      end

      it 'resolves the bare served name the same way as its prefixed spelling' do
        expect(catalog.rule_for_spelling('get_workitem_notes')).to eq('get_work_item_notes')
        expect(catalog.rule_for_spelling('search')).to eq('search')
      end

      it 'returns nil for a bare name served by a tool that several catalog rules govern' do
        expect(catalog.rule_for_spelling('save_work_item')).to be_nil
      end

      it 'returns nil for names the MCP server does not serve' do
        expect(catalog.rule_for_spelling('gitlab_not_served')).to be_nil
        expect(catalog.rule_for_spelling('not_served')).to be_nil
      end
    end

    describe '#recorded_names_for' do
      it 'returns the rule with the prefixed and bare spellings it alone governs' do
        expect(catalog.recorded_names_for('get_work_item_notes'))
          .to contain_exactly('get_work_item_notes', 'gitlab_get_workitem_notes', 'get_workitem_notes')
        expect(catalog.recorded_names_for('search')).to contain_exactly('search', 'gitlab_search')
        expect(catalog.recorded_names_for('get_merge_request'))
          .to contain_exactly('get_merge_request', 'gitlab_get_merge_request')
      end

      it 'leaves out a spelling that several rules govern' do
        expect(catalog.recorded_names_for('create_work_item')).to contain_exactly('create_work_item')
        expect(catalog.recorded_names_for('update_work_item')).to contain_exactly('update_work_item')
      end

      it 'returns only the name itself for a tool the MCP server does not serve' do
        expect(catalog.recorded_names_for('run_command')).to contain_exactly('run_command')
        expect(catalog.recorded_names_for('gitlab_save_work_item')).to contain_exactly('gitlab_save_work_item')
      end

      it 'is the inverse of rule_for_spelling' do
        %w[gitlab_search gitlab_get_merge_request gitlab_get_workitem_notes get_workitem_notes].each do |spelling|
          expect(catalog.recorded_names_for(catalog.rule_for_spelling(spelling))).to include(spelling)
        end
      end

      it 'returns nothing for a name the card shows under another row' do
        expect(catalog.recorded_names_for('get_workitem_notes')).to be_empty
        expect(catalog.recorded_names_for('gitlab_search')).to be_empty
      end

      # The card names a recorded tool through Registry.governed_name_for, falling back to the name.
      it 'returns only names the card folds back into the row' do
        %w[get_work_item_notes search get_merge_request create_work_item run_command].each do |row|
          card_names = catalog.recorded_names_for(row).map do |name|
            Ai::ToolRules::Registry.governed_name_for(name, mcp_tools: catalog) || name
          end

          expect(card_names).to all(eq(row))
        end
      end

      it 'keeps a first-party name on its own row, as the card does' do
        first_party_tools = Ai::ToolRules::FirstPartyTools.new(['gitlab_get_merge_request'])

        expect(catalog.recorded_names_for('get_merge_request', first_party_tools: first_party_tools))
          .to contain_exactly('get_merge_request')
        expect(catalog.recorded_names_for('gitlab_get_merge_request', first_party_tools: first_party_tools))
          .to contain_exactly('gitlab_get_merge_request')
      end

      context 'when a served tool is spelled as a catalog name' do
        let(:served_tools) { super().merge('issue_search' => tool_double({ readOnlyHint: true })) }

        it 'keeps the spelling on its own row, as the card does' do
          expect(catalog.recorded_names_for('issue_search')).to contain_exactly('issue_search')
          expect(catalog.recorded_names_for('gitlab_issue_search')).to contain_exactly('gitlab_issue_search')
        end
      end
    end

    context 'with a request store', :request_store do
      it 'builds the manager once and reuses the result' do
        expect(::Mcp::Tools::Manager).to receive(:new).once.and_call_original

        expect(described_class.for(namespace)).to equal(described_class.for(namespace))
      end
    end
  end

  describe '.none' do
    it 'answers every query as empty' do
      catalog = described_class.none

      expect(catalog).to be_empty
      expect(catalog.rulable_names).to be_empty
      expect(catalog.action_type_for('search')).to be_nil
      expect(catalog.spellings_for('search')).to be_empty
      expect(catalog.recorded_names_for('search')).to contain_exactly('search')
    end
  end
end
