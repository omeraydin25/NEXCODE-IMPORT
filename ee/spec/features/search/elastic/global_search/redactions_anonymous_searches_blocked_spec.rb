# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Global elastic search redactions', :elastic_delete_by_query, feature_category: :global_search do
  context 'when global_search_block_anonymous_searches_enabled is enabled' do
    before do
      stub_application_setting(global_search_block_anonymous_searches_enabled: true)
    end

    it_behaves_like 'a redacted search results page', include_anonymous: false do
      let(:search_path) { explore_root_path }
    end
  end
end
