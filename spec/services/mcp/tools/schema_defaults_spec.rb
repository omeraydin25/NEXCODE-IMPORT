# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'MCP tool schemas', feature_category: :mcp_server do
  Mcp::Tools::Manager.new.tools.each do |name, registered_tool|
    describe name do
      let(:tool) { registered_tool }

      it_behaves_like 'an MCP tool that states no defaults'
    end
  end
end
