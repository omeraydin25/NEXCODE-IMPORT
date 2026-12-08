# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::McpTool, feature_category: :ai_catalog_curation do
  describe 'included modules' do
    subject { described_class }

    it { is_expected.to include(ActiveRecord::FixedItemsModel::Model) }
    it { is_expected.to include(GlobalID::Identification) }
  end

  describe 'validations' do
    it { is_expected.to validate_presence_of(:name) }
    it { is_expected.to validate_presence_of(:title) }
  end

  describe '.fixed_items' do
    it 'returns tools from Mcp::Tools::Manager' do
      items = described_class.fixed_items

      expect(items).to be_an(Array)
      expect(items).to all(include(:name, :title, :description))
    end

    it 'humanizes tool names for the title' do
      items = described_class.fixed_items

      items.each do |item|
        expect(item[:title]).not_to include('_')
      end
    end

    it 'includes the Orbit command wrapper tools so they can be selected from the picker' do
      names = described_class.fixed_items.pluck(:name)

      expect(names).to include(*::API::Orbit::McpHandlers::ToolCatalog::COMMAND_TOOL_NAMES)
    end

    it 'prefixes Orbit tool titles so they are discoverable by name' do
      orbit_tool_names = ::API::Orbit::McpHandlers::ToolCatalog::COMMAND_TOOL_NAMES

      orbit_items = described_class.fixed_items.select do |item|
        orbit_tool_names.include?(item[:name])
      end

      expect(orbit_items).not_to be_empty
      expect(orbit_items).to all(include(title: a_string_starting_with('Orbit: ')))
    end

    it 'excludes the legacy Orbit tools from the catalog' do
      names = described_class.fixed_items.pluck(:name)

      expect(names).not_to include('query_graph', 'get_graph_schema', 'get_graph_status')
    end

    context 'when SafeRequestStore is active', :request_store do
      it 'memoizes the result within a request' do
        first_call = described_class.fixed_items
        second_call = described_class.fixed_items

        expect(first_call).to equal(second_call)
      end
    end

    it 'uses the human description of each tool rather than the LLM-facing description' do
      tool = Mcp::Tools::Manager.new.list_tools.fetch('get_duo_session')
      item = described_class.fixed_items.find { |i| i[:name] == 'get_duo_session' }

      expect(item[:description]).to eq(tool.human_description)
      expect(item[:description]).not_to eq(tool.description)
    end

    context 'when a tool has an unusable human description' do
      let(:tool) do
        instance_double(Mcp::Tools::Base::BaseService, human_description: human_description, unlisted?: false)
      end

      let(:description) { described_class.fixed_items.find { |i| i[:name] == 'bad_tool' }[:description] }

      before do
        manager = instance_double(Mcp::Tools::Manager)
        allow(Mcp::Tools::Manager).to receive(:new).and_return(manager)
        allow(manager).to receive(:list_tools).and_return({ 'bad_tool' => tool })
      end

      context 'when it is missing' do
        let(:human_description) { nil }

        it 'falls back to DEFAULT_DESCRIPTION instead of breaking the catalog' do
          expect(description).to eq(described_class::DEFAULT_DESCRIPTION)
        end
      end

      context 'when it is longer than the limit' do
        let(:human_description) { 'a' * (Ai::Catalog::ToolDescription::MAX_LENGTH + 1) }

        it 'truncates it to the limit' do
          expect(description.length).to eq(Ai::Catalog::ToolDescription::MAX_LENGTH)
        end
      end
    end
  end

  describe 'unlisted tools' do
    it 'marks only intentionally retired tools as unlisted' do
      orbit_names = ::API::Orbit::McpHandlers::ToolCatalog::COMMAND_TOOL_NAMES
      discovered = described_class.fixed_items.reject { |item| orbit_names.include?(item[:name]) }
      unlisted_names = discovered.select { |item| item[:unlisted] }.pluck(:name)

      # Tools hidden from discovery because a replacement supersedes them. A tool
      # showing up here unexpectedly means something unlisted itself by accident.
      expect(unlisted_names).to contain_exactly(
        'create_issue', 'get_workitem_notes', 'get_issue', 'get_merge_request_conflicts',
        'get_merge_request_commits', 'get_merge_request_pipelines',
        'get_merge_request_diffs', 'get_pipeline_jobs', 'get_merge_request_notes',
        'manage_pipeline'
      )
    end

    context 'when a tool marks itself unlisted' do
      let(:unlisted_tool) do
        Class.new do
          def human_description
            'Hidden tool'
          end

          def unlisted?
            true
          end
        end.new
      end

      before do
        manager = instance_double(Mcp::Tools::Manager)
        allow(Mcp::Tools::Manager).to receive(:new).and_return(manager)
        allow(manager).to receive(:list_tools).and_return({ 'hidden_tool' => unlisted_tool })
      end

      it 'carries the unlisted flag into the item' do
        item = described_class.fixed_items.find { |i| i[:name] == 'hidden_tool' }

        expect(item[:unlisted]).to be(true)
      end
    end
  end

  describe 'beta flag' do
    it 'marks only the Orbit tools as beta' do
      orbit_tool_names = ::API::Orbit::McpHandlers::ToolCatalog::COMMAND_TOOL_NAMES
      orbit_tools, discovered_tools = described_class.all.partition do |tool|
        orbit_tool_names.include?(tool.name)
      end

      expect(orbit_tools).not_to be_empty
      expect(orbit_tools.map(&:beta)).to all(be(true))
      expect(discovered_tools).not_to be_empty
      expect(discovered_tools.map(&:beta)).to all(be(false))
    end
  end

  describe '.find_by_name' do
    it 'returns the tool matching the given name' do
      tool = described_class.all.first
      found = described_class.find_by_name(tool.name)

      expect(found).to be_present
      expect(found.name).to eq(tool.name)
    end

    it 'returns nil when no tool matches' do
      expect(described_class.find_by_name('nonexistent_tool')).to be_nil
    end
  end

  describe '.all' do
    it 'returns discovered MCP tools' do
      expect(described_class.all.size).to be_positive
    end
  end

  describe 'tool attributes' do
    it 'each tool has a name, title, and description' do
      described_class.all.each do |tool| # rubocop:disable Rails/FindEach -- FixedItemsModel does not support find_each
        expect(tool.name).to be_present
        expect(tool.title).to be_present
        expect(tool.description).to be_present
      end
    end
  end
end
