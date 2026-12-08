# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Wikis Integration (GraphQL and REST fixtures)', type: :request, feature_category: :wiki do
  include ApiHelpers
  include GraphqlHelpers
  include JavaScriptFixturesHelpers
  include WikiHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:project, freeze: false) { create(:project, maintainers: user) }
  let_it_be(:group, freeze: false) { create(:group, owners: user) }
  let_it_be(:project_wiki_page) do
    create(:wiki_page, wiki: project.wiki, title: 'My Cool Wiki Page', content: 'Example')
  end

  let_it_be(:group_wiki_page) do
    create(:wiki_page, wiki: group.wiki, title: 'My Cool Wiki Page', content: 'Example')
  end

  graphql_output_path = 'graphql/wikis/integration/'
  rest_output_path = 'wikis/integration/'

  before do
    stub_group_wikis(true)
    sign_in(user)
  end

  describe GraphQL::Query do
    let(:wiki_page_query) { get_graphql_query_as_string('wikis/graphql/wiki_page.query.graphql') }
    let(:auto_commit_message_preference_query) do
      get_graphql_query_as_string('wikis/graphql/auto_commit_message_preference.query.graphql')
    end

    it "#{graphql_output_path}wiki_page_query.query.graphql.json" do
      post_graphql(wiki_page_query, current_user: user,
        variables: { slug: project_wiki_page.slug, projectId: project.to_global_id.to_s })

      expect_graphql_errors_to_be_empty
    end

    it "#{graphql_output_path}wiki_page_query_group.query.graphql.json" do
      post_graphql(wiki_page_query, current_user: user,
        variables: { slug: group_wiki_page.slug, namespaceId: group.to_global_id.to_s })

      expect_graphql_errors_to_be_empty
    end

    it "#{graphql_output_path}auto_commit_message_preference.query.graphql.json" do
      post_graphql(auto_commit_message_preference_query, current_user: user)

      expect_graphql_errors_to_be_empty
    end
  end

  describe 'wiki page content API' do
    it "#{rest_output_path}project_wiki_page_content.json" do
      get api("/projects/#{project.id}/wikis/#{project_wiki_page.slug}", user), params: { render_html: true }

      expect(response).to have_gitlab_http_status(:ok)
    end

    it "#{rest_output_path}group_wiki_page_content.json" do
      get api("/groups/#{group.id}/wikis/#{group_wiki_page.slug}", user), params: { render_html: true }

      expect(response).to have_gitlab_http_status(:ok)
    end
  end

  describe 'existing wiki page' do
    it "#{rest_output_path}project_wiki_page.html" do
      get wiki_page_path(project.wiki, project_wiki_page)

      expect(response).to have_gitlab_http_status(:ok)
    end

    it "#{rest_output_path}group_wiki_page.html" do
      get wiki_page_path(group.wiki, group_wiki_page)

      expect(response).to have_gitlab_http_status(:ok)
    end
  end

  shared_examples 'a new wiki page form' do |prefix|
    let_it_be(:template) do
      create(:wiki_page, wiki: form_container.wiki, title: 'templates/Template title 1', content: 'Template 1 content')
    end

    before_all do
      create(:wiki_page, wiki: form_container.wiki, title: 'templates/Template title 2', content: 'Template 2 content')
    end

    def wiki_app_dataset
      Nokogiri::HTML(response.body).at_css('#js-vue-wiki-app')
    end

    it "#{rest_output_path}#{prefix}_wiki_new_page.html" do
      get new_page_path

      expect(response).to have_gitlab_http_status(:ok)

      dataset = wiki_app_dataset
      expect(Gitlab::Json::SafeParser.parse(dataset['data-page-info'])).to include(
        'persisted' => false,
        'title' => Wiki::HOMEPAGE,
        'wiki_path' => form_container.wiki.wiki_base_path,
        'uploads_path' => end_with(attachments_api_path)
      )
      expect(dataset['data-templates-url']).to end_with('/-/wikis/templates')
      expect(Gitlab::Json::SafeParser.parse(dataset['data-format-options']))
        .to eq(Wiki::VALID_USER_MARKUPS.to_h { |format, markup| [markup[:name], format.to_s] })
      expect(Gitlab::Json::SafeParser.parse(dataset['data-templates']).pluck('title'))
        .to contain_exactly('Template title 1', 'Template title 2')
    end

    context 'with a template' do
      let(:raw_path) { "#{wiki_page_path(form_container.wiki, template)}/raw" }
      let(:response) { { path: raw_path, content: integration_session.response.body }.to_json }

      it "#{rest_output_path}#{prefix}_wiki_template_raw.json" do
        get raw_path

        expect(integration_session.response).to have_gitlab_http_status(:ok)
        expect(integration_session.response.body).to eq('Template 1 content')
      end
    end

    it "#{rest_output_path}#{prefix}_wiki_attachment_upload.json" do
      post api(attachments_api_path, user), params: { file: fixture_file_upload('spec/fixtures/dk.png', 'image/png') }

      expect(response).to have_gitlab_http_status(:created)
      expect(json_response['link']['markdown']).to match(%r{\A!\[dk\]\(uploads/\h{32}/dk\.png\)\z})
    end
  end

  describe 'new group wiki page' do
    let_it_be(:form_container, freeze: false) { create(:group, path: 'wiki-form-group', owners: user) }
    let(:new_page_path) { group_wiki_path(form_container, Wiki::HOMEPAGE, view: 'create') }
    let(:attachments_api_path) { "/groups/#{form_container.id}/wikis/attachments" }

    it_behaves_like 'a new wiki page form', 'group'
  end

  describe 'new project wiki page' do
    let_it_be(:form_container, freeze: false) { create(:project, path: 'wiki-form-project', maintainers: user) }
    let(:new_page_path) { project_wiki_path(form_container, Wiki::HOMEPAGE, view: 'create') }
    let(:attachments_api_path) { "/projects/#{form_container.id}/wikis/attachments" }

    it_behaves_like 'a new wiki page form', 'project'
  end
end
