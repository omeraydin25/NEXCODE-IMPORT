# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'explore/gitlab_intelligence/index.html.haml', feature_category: :custom_dashboards_foundation do
  it 'renders the Vue app with its base path' do
    render

    expect(rendered).to have_css('#js-explore-gitlab-intelligence[data-base-path="/explore/gitlab-intelligence"]')
  end

  it 'sets the page title' do
    allow(view).to receive(:page_title)

    render

    expect(view).to have_received(:page_title).with(s_('GitLabIntelligence|GitLab Intelligence'))
  end
end
