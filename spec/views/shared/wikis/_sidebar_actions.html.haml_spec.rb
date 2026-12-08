# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'shared/wikis/_sidebar_actions.html.haml', feature_category: :wiki do
  let(:project) { build_stubbed(:project) }
  let(:wiki) { Wiki.for_container(project, project.first_owner) }
  let(:button) { Nokogiri::HTML.fragment(rendered).at_css('[data-testid="edit-wiki-sidebar-button"]') }

  before do
    assign(:wiki, wiki)
  end

  context 'without a custom sidebar' do
    before do
      allow(view.request).to receive(:fullpath).and_return('/group/project/-/wikis/home')
    end

    it 'links to creating the custom sidebar with the current page as back_url' do
      render

      query = Rack::Utils.parse_query(URI.parse(button['href']).query)

      expect(query).to include('view' => 'create', 'back_url' => '/group/project/-/wikis/home')
      expect(button['aria-label']).to eq(s_('Wiki|Add custom sidebar'))
      expect(button['title']).to eq(s_('Wiki|Add custom sidebar'))
    end
  end

  context 'with a custom sidebar' do
    before do
      assign(:sidebar_page, instance_double(WikiPage))
    end

    it 'links to editing the custom sidebar' do
      render

      expect(button['href']).to include('edit=true')
      expect(button['href']).not_to include('action=edit')
      expect(button['aria-label']).to eq(s_('Wiki|Edit custom sidebar'))
      expect(button['title']).to eq(s_('Wiki|Edit custom sidebar'))
    end
  end
end
