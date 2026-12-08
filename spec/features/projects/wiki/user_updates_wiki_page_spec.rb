# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Project wiki > User updates wiki page', :js, feature_category: :wiki do
  include WikiHelpers
  include RichTextEditorHelpers

  let_it_be(:user) { create(:user) }

  let(:wiki) { create(:project_wiki, user: user, project: project) }
  let(:project) { create(:project, namespace: user.namespace, creator: user) }
  let(:diagramsnet_url) { 'https://embed.diagrams.net' }

  before do
    stub_feature_flags(wiki_collaborative_editing: false)
    sign_in(user)
    allow(Gitlab::CurrentSettings).to receive_messages(diagramsnet_enabled: true, diagramsnet_url: diagramsnet_url)
  end

  context 'when cancelling the first page on an empty wiki', :js do
    before do
      visit(wiki_page_path(wiki, 'other'))
      click_link "Create your first page"

      page.within(find('.js-panel-actions-portal-target', visible: :all)) do
        click_on('Cancel')
      end
    end

    it 'redirects to the wiki index' do
      expect(page).to have_current_path wiki_path(wiki)
    end
  end

  context 'when wiki is not empty', :js do
    let!(:wiki_page) { create(:wiki_page, wiki: wiki, title: 'home', content: 'Home page') }

    before do
      visit(wiki_path(wiki))

      click_on('Edit')
    end

    it 'updates a page' do
      fill_in(:wiki_content, with: 'My awesome wiki!')
      save_changes

      expect(page).to have_content('Home')
      expect(page).to have_content("Last edited by #{user.name}")
      expect(page).to have_content('My awesome wiki!')
    end

    it 'opens and closes the page content editor in full screen' do
      within('.wiki-form') { click_button 'Go full screen' }

      expect(page).to have_link('Exit full screen')

      find_field(:wiki_content).send_keys(:escape)

      expect(page).to have_no_link('Exit full screen')
    end

    it 'updates entry in redirects.yml file on changing page path' do
      wiki.repository.update_file(
        user, '.gitlab/redirects.yml',
        "home2: home\nfoo: bar",
        message: 'Add redirect', branch_name: wiki.default_branch
      )

      click_on('Edit page options')
      fill_in(:wiki_path, with: 'home2')
      fill_in(:wiki_content, with: 'My awesome wiki!')
      save_changes

      expect(page).to have_content('Home')
      expect(page).to have_content('My awesome wiki!')

      expect(wiki.repository.blob_at(wiki.default_branch,
        '.gitlab/redirects.yml').data).to eq("---\nfoo: bar\nhome: home2\n")
    end

    it_behaves_like 'wiki file attachments'

    context 'when multiple people edit the page at the same time' do
      it 'shows a conflict message and preserves user changes in the wiki editor', :js do
        wiki_page.update(content: 'Some Other Updates') # rubocop:disable Rails/SaveBang -- WikiPage has no update! method

        fill_in('Content', with: 'Updated Wiki Content')
        save_changes

        expect(page).to have_content('Someone edited the page the same time you did.', count: 1)
        expect(find('textarea#wiki_content').value).to eq('Updated Wiki Content')
      end
    end

    it_behaves_like 'rich text editor - diagrams'
  end

  context 'when the page is edited in the rich text editor', :js do
    let!(:wiki_page) { create(:wiki_page, wiki: wiki, title: 'home', content: 'Home page') }

    before do
      visit wiki_page_path(wiki, wiki_page, action: :edit)
    end

    it 'saves content written in the rich text editor', feature_category: :markdown do
      page.within('.wiki-form') do
        switch_to_content_editor

        expect(page).to have_css(content_editor_testid, text: 'Home page')

        type_in_content_editor :end
        type_in_content_editor ' **bold** text'
        wait_until_hidden_field_is_updated(/Home page \*\*bold\*\* text/)
      end

      submit_form('Save changes')

      within_testid('wiki-page-content') do
        expect(page).to have_css('strong', text: 'bold')
      end
    end
  end

  context 'when the page is in a subdir', :js do
    let(:page_name) { 'page_name' }
    let(:page_dir) { "foo/bar/#{page_name}" }
    let!(:wiki_page) { create(:wiki_page, wiki: wiki, title: page_dir, content: 'Home page') }

    before do
      visit wiki_page_path(wiki, wiki_page, action: :show, edit: 'true')

      click_on('Edit page options')
    end

    it 'updates the content' do
      fill_in('Content', with: 'Updated Wiki Content')
      save_changes

      within_testid('wiki-page-content') do
        expect(page).to have_content('Updated Wiki Content')
      end
    end

    it 'does not move the page to root folder on changing the title' do
      fill_in(:wiki_title, with: "/#{page_name}")

      save_changes

      expect(page).to have_current_path(wiki_page_path(wiki, page_dir), ignore_query: true)
    end

    it 'moves the page to the root folder on changing the path', :js do
      fill_in(:wiki_path, with: "/#{page_name}")

      save_changes

      expect(page).to have_current_path(wiki_page_path(wiki, page_name), ignore_query: true)
    end

    it 'moves the page to other dir on changing the path', :js do
      new_page_dir = "foo1/bar1/#{page_name}"

      fill_in(:wiki_path, with: new_page_dir)

      save_changes

      expect(page).to have_current_path(wiki_page_path(wiki, new_page_dir), ignore_query: true)
    end

    it 'does not move the page to other dir on changing the title' do
      new_page_dir = "foo1/bar1/#{page_name}"

      fill_in(:wiki_title, with: new_page_dir)

      save_changes

      expect(page).to have_current_path(wiki_page_path(wiki, page_dir), ignore_query: true)
    end

    it 'remains in the same place if path has not changed', :js do
      original_path = wiki_page_path(wiki, wiki_page)

      fill_in(:wiki_path, with: page_name)

      save_changes

      expect(page).to have_current_path(original_path, ignore_query: true)
    end

    it 'can be moved to a different dir with a different name by changing the path', :js do
      new_page_dir = "foo1/bar1/new_page_name"

      fill_in(:wiki_path, with: new_page_dir)

      save_changes

      expect(page).to have_current_path(wiki_page_path(wiki, new_page_dir), ignore_query: true)
    end

    it 'can be renamed and moved to the root folder by changing the path', :js do
      new_name = 'new_page_name'

      fill_in(:wiki_path, with: "/#{new_name}")

      save_changes

      expect(page).to have_current_path(wiki_page_path(wiki, new_name), ignore_query: true)
    end

    it 'squishes the path before creating the page', :js do
      new_page_dir = "  foo1 /  bar1  /  #{page_name}  "

      fill_in(:wiki_path, with: new_page_dir)

      save_changes

      expect(page).to have_current_path(wiki_page_path(wiki, "foo1/bar1/#{page_name}"), ignore_query: true)
    end

    it_behaves_like 'wiki file attachments'
  end

  context 'when an existing page exceeds the content size limit' do
    let!(:wiki_page) { create(:wiki_page, wiki: wiki, content: "one\ntwo\nthree") }

    before do
      stub_application_setting(wiki_page_max_content_bytes: 10)

      visit wiki_page_path(wiki_page.wiki, wiki_page, action: :show, edit: 'true')
    end

    it 'allows changing the path if the content does not change', :js do
      click_on('Edit page options')
      fill_in :wiki_path, with: 'new-path'
      save_changes

      expect(page).to have_current_path(wiki_page_path(wiki_page.wiki, 'new-path'), ignore_query: true)
    end

    it 'shows a validation error when trying to change the content', :js do
      fill_in 'Content', with: 'new content'
      save_changes

      expect(page).to have_content('Could not update wiki page')
    end
  end
end
