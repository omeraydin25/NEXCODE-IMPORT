# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Group wiki > User uses wiki shortcuts', feature_category: :wiki do
  include WikiHelpers

  let_it_be(:user) { create(:user) }

  let(:group) { create(:group) }
  let(:wiki) { create(:group_wiki, user: user, group: group) }
  let(:wiki_page) { create(:wiki_page, wiki: wiki, title: 'home', content: 'Home page') }

  before do
    stub_group_wikis(true)
    wiki.container.add_owner(user)
    sign_in(user)
    visit wiki_page_path(wiki, wiki_page)
  end

  it 'visits edit wiki page using "e" keyboard shortcut', :js do
    find('body').native.send_key('e')

    expect(find('#wiki_title').value).to eq('home')
  end
end
