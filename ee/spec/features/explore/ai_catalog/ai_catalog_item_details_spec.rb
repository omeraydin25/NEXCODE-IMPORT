# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'AI Catalog Item Details', :js, :with_current_organization, feature_category: :ai_catalog_curation do
  include Ai::Catalog::TestHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :public, :in_group, maintainers: user) }

  before do
    enable_ai_catalog
    sign_in(user)
  end

  # Skills (https://gitlab.com/groups/gitlab-org/-/work_items/22961) and factories
  # (https://gitlab.com/gitlab-org/gitlab/-/issues/641248) have no detail page yet.
  (Ai::Catalog::Item.item_types.keys - %w[foundational_agent skill software_factory]).each do |item_type_name|
    describe "#{item_type_name.humanize} detail page" do
      let_it_be(:item) do
        create(:"ai_catalog_#{item_type_name}", :public, project: project, name: "Test #{item_type_name.humanize}")
      end

      it "displays #{item_type_name} name when visiting #{item_type_name} detail URL" do
        url = Gitlab::UrlBuilder.build(item, only_path: true)

        visit url

        expect(page).to have_content("Test #{item_type_name.humanize}")
      end
    end
  end
end
