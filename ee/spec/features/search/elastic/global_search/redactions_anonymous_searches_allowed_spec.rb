# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Global elastic search redactions', :elastic_delete_by_query, feature_category: :global_search do
  context 'when global_search_block_anonymous_searches_enabled is disabled' do
    before do
      stub_application_setting(global_search_block_anonymous_searches_enabled: false)
    end

    it_behaves_like 'a redacted search results page' do
      let(:search_path) { explore_root_path }
    end
  end
end
