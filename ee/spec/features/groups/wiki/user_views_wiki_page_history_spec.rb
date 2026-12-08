# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Group wiki > User views wiki page history', :js, feature_category: :wiki do
  include WikiHelpers

  let_it_be(:user) { create(:user) }

  let(:group) { create(:group) }
  let(:wiki) { create(:group_wiki, user: user, group: group) }
  let(:wiki_page) { create(:wiki_page, wiki: wiki, title: 'home', content: 'home content') }
  let(:first_commit) { wiki.commit('HEAD^') }
  let(:last_commit) { wiki.commit }

  before do
    stub_group_wikis(true)
    group.add_owner(user)
    wiki_page.update(message: '<script>alert(true)</script>', content: 'updated content') # rubocop:disable Rails/SaveBang -- not an ActiveRecord

    sign_in(user)
  end

  context 'with the Vue history' do
    before do
      visit(wiki_page_path(wiki, wiki_page, action: :history))
    end

    it 'shows the heading, the version count and the wiki actions', :aggregate_failures do
      expect(page).to have_testid('page-heading', text: 'History')
      expect(page).to have_testid('crud-title', text: 'Versions')
      expect(page).to have_testid('crud-count', text: '2')
      expect(page).to have_testid('wiki-more-dropdown', count: 1)
    end

    it 'lists the versions, most recent first', :aggregate_failures do
      within_testid('wiki-history-table') do
        expect(page).to have_link('v2',
          href: wiki_page_path(wiki, wiki_page, version_id: last_commit.id, version_number: 2))
        expect(page).to have_link('v1',
          href: wiki_page_path(wiki, wiki_page, version_id: first_commit.id, version_number: 1))
        expect(page).to have_text(user.name)
      end
    end

    it 'links each commit message to the diff', :aggregate_failures do
      within_testid('wiki-history-table') do
        expect(page).to have_link("#{user.username} created page: home",
          href: wiki_page_path(wiki, wiki_page, version_id: first_commit.id, action: :diff))
        expect(page).to have_link('<script>alert(true)</script>',
          href: wiki_page_path(wiki, wiki_page, version_id: last_commit.id, action: :diff))
      end
    end
  end

  context 'when wiki_vue_pages is disabled' do
    before do
      stub_feature_flags(wiki_vue_pages: false)

      visit(wiki_page_path(wiki, wiki_page, action: :history))
    end

    it 'shows the HAML history table', :aggregate_failures do
      expect(page).to have_testid('page-heading', text: 'History')
      expect(page).to have_testid('wiki-more-dropdown', count: 1)

      within_testid('wiki-history-table') do
        expect(page).to have_link('v2',
          href: wiki_page_path(wiki, wiki_page, version_id: last_commit.id, version_number: 2))
        expect(page).to have_link('<script>alert(true)</script>',
          href: wiki_page_path(wiki, wiki_page, version_id: last_commit.id, action: :diff))
      end
    end
  end
end
