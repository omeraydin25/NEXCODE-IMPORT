# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Project wiki > User deletes wiki page', :js, feature_category: :wiki do
  include WikiHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:developer, freeze: false) { create(:user) }

  let(:wiki) { create(:project_wiki, user: user, project: project) }
  let(:project) { create(:project, namespace: user.namespace, creator: user) }
  let(:wiki_page) { create(:wiki_page, wiki: wiki) }

  before do
    wiki.container.add_developer(developer)

    sign_in(user)
    visit wiki_page_path(wiki, wiki_page)
  end

  shared_examples 'deletes a wiki page' do
    specify 'deletes a page', :js do
      within_testid('wiki-more-dropdown') { click_button }
      click_button s_('WikiPageConfirmDelete|Delete page')
      find_by_testid('confirm-deletion-button').click

      expect(page).to have_content('Wiki page was successfully deleted.')
    end
  end

  context 'when user is the owner or maintainer' do
    it_behaves_like 'deletes a wiki page'
  end

  context 'when user is a developer' do
    let(:user) { developer }

    it_behaves_like 'deletes a wiki page'
  end
end
