# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Rich text editor Integration (preview fixtures)', type: :request, feature_category: :markdown do
  include JavaScriptFixturesHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:referenced_user) { create(:user, :with_namespace, name: 'abc123', username: 'abc123') }
  let_it_be(:project, freeze: false) { create(:project, maintainers: [user, referenced_user]) }
  let_it_be(:issue) { create(:issue, project: project, title: 'My Cool Linked Issue') }
  let_it_be(:merge_request) do
    create(:merge_request, source_project: project, source_branch: 'branch-1', title: 'My Cool Merge Request')
  end

  let_it_be(:label) { create(:label, project: project, title: 'My Cool Label') }
  let_it_be(:milestone) { create(:milestone, project: project, title: 'My Cool Milestone') }
  let_it_be(:wiki_page) { create(:wiki_page, wiki: project.wiki, title: 'My Cool Wiki Page', content: 'Example') }
  let_it_be(:group, freeze: false) do
    create(:group, path: 'cool-group', owners: user, developers: referenced_user)
  end

  let_it_be(:group_wiki_page) { create(:wiki_page, wiki: group.wiki, title: 'My Cool Wiki Page', content: 'Example') }
  let_it_be(:group_project) { create(:project, group: group, path: 'cool-project') }
  let_it_be(:group_issue) { create(:issue, project: group_project, title: 'My Cool Linked Issue') }
  let_it_be(:group_merge_request) do
    create(:merge_request, source_project: group_project, source_branch: 'branch-1', title: 'My Cool Merge Request')
  end

  let_it_be(:group_label) { create(:group_label, group: group, title: 'My Cool Label') }
  let_it_be(:group_milestone) { create(:milestone, group: group, title: 'My Cool Milestone') }

  let(:upload_secret) { '0123456789abcdef0123456789abcdef' }

  before do
    stub_config_setting(host: 'gitlab.example.com')
    allow(FileUploader).to receive(:generate_secret).and_return(upload_secret)
    sign_in(user)
  end

  def typed_prefixes(text)
    (2..text.length).map { |length| text[0, length] }
  end

  def reference_lookup(reference)
    "#{reference} #{reference}+ #{reference}+s"
  end

  # @note Keep in sync with buildMarkdown in app/assets/javascripts/content_editor/services/rouge_highlight_plugin.js
  def rouge_highlight_request(language, text)
    "gl-rouge-block-0\n\n```#{language}\n#{text}\n```"
  end

  def typed_rouge_highlight_requests(language, text)
    (1..text.length).map { |length| rouge_highlight_request(language, text[0, length]) }
  end

  def expect_previews_recorded(path = project_preview_markdown_path(project, preview_params), as: :json)
    snippets.each do |text|
      post path, params: { text: text }, as: as

      expect(integration_session.response).to have_gitlab_http_status(:ok)

      previews[text] = integration_session.response.parsed_body
    end
  end

  describe 'preview_markdown' do
    let(:preview_params) { { target_type: 'WorkItem', render_quick_actions: 'true', no_header_anchors: 'false' } }
    let(:snippets) do
      [
        'Undo keeps this text',
        'Server: %{gitlab_server}',
        '%{gitlab_server}',
        'The energy is $E = mc^2$ here',
        "| First Header | Second Header |\n|--------------|---------------|\n" \
          "| Content from cell 1 | Content from cell 2 |\n\nContent below table",
        "- [ ] checklist\n  - [ ] nested checklist\n  - [ ] nested checklist 2",
        "| header | header |\n| ------ | ------ |\n|        |        |\n|        |        |",
        '@abc123 @abc123+ @abc123+s',
        'Typing text in the content editor',
        "```\nvar test1 10\n// testing comment\n/usr/bin/env bash\ntest 1\n```\n\nNotes",
        "[sample.pdf](/uploads/#{upload_secret}/sample.pdf)",
        "![big-image](/uploads/#{upload_secret}/big-image.png)",
        "![video_sample](/uploads/#{upload_secret}/video_sample.mp4)",
        "[link](/uploads/#{upload_secret}/big-image.png)",
        "[link](/uploads/#{upload_secret}/video_sample.mp4)",
        '[link](https://gitlab.com)',
        '[link](https://about.gitlab.com)',
        '[link](https://en.wikipedia.org/wiki/Shiba_Inu)',
        'Some **rich** _text_ ~~content~~ [link](https://gitlab.com)',
        '* one',
        'one',
        *typed_prefixes('/assign'),
        *typed_prefixes('/label'),
        *typed_prefixes('/milestone'),
        '/assign @',
        '/assign @a',
        '/assign @ab',
        '/assign @abc',
        '/assign @abc123',
        '/label \~',
        '/label \~M',
        '/label \~My',
        '/label ~"My Cool Label"',
        '/milestone %',
        '/milestone %M',
        '/milestone %My',
        '/milestone %"My Cool Milestone"',
        *['#1', '!1', '@a', '@abc', '@abfoo', '/assign', '/label', '/milestone', '%My', '~My', '%"My Cool Milestone"']
          .map { |reference| reference_lookup(reference) },
        rouge_highlight_request('markdown', 'Some **rich** _text_ ~~content~~ [link](https://gitlab.com)'),
        *typed_rouge_highlight_requests('javascript', 'var a = 0'),
        *typed_rouge_highlight_requests('nomnoml', 'test')
      ]
    end

    let(:previews) { {} }
    let(:response) { { params: preview_params, previews: previews }.to_json }

    it 'rich_text_editor/integration/preview_markdown.json' do
      expect_previews_recorded
    end
  end

  describe 'plain text preview_markdown' do
    let(:preview_params) { { target_type: 'WorkItem' } }
    let(:snippets) { ['test'] }
    let(:previews) { {} }
    let(:response) { { params: preview_params, previews: previews }.to_json }

    it 'rich_text_editor/integration/preview_markdown_plain_text.json' do
      expect_previews_recorded
    end
  end

  describe 'autocomplete sources' do
    it 'rich_text_editor/integration/autocomplete_members.json' do
      get members_project_autocomplete_sources_path(project, type: 'WorkItem')

      expect(response).to have_gitlab_http_status(:ok)
    end

    context 'with a member with a long name' do
      let_it_be(:long_name_member) { create(:user, name: 'ReallyLongUsername1234567890') }

      before_all do
        project.add_developer(long_name_member)
      end

      it 'rich_text_editor/integration/autocomplete_members_long_name.json' do
        get members_project_autocomplete_sources_path(project, type: 'WorkItem')

        expect(response).to have_gitlab_http_status(:ok)
        expect(Gitlab::Json::SafeParser.parse(response.body).pluck('name')).to include('ReallyLongUsername1234567890')
      end
    end

    it 'rich_text_editor/integration/autocomplete_labels.json' do
      get labels_project_autocomplete_sources_path(project, type: 'WorkItem')

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'rich_text_editor/integration/autocomplete_milestones.json' do
      get milestones_project_autocomplete_sources_path(project, type: 'WorkItem')

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'rich_text_editor/integration/autocomplete_issues.json' do
      get issues_project_autocomplete_sources_path(project, type: 'WorkItem')

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'rich_text_editor/integration/autocomplete_merge_requests.json' do
      get merge_requests_project_autocomplete_sources_path(project, type: 'WorkItem')

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'rich_text_editor/integration/autocomplete_commands.json' do
      get commands_project_autocomplete_sources_path(project, type: 'WorkItem')

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'rich_text_editor/integration/autocomplete_wikis.json' do
      get wikis_project_autocomplete_sources_path(project, type: 'WorkItem')

      expect(response).to have_gitlab_http_status(:ok)
    end
  end

  describe 'group autocomplete sources' do
    include WikiHelpers

    before do
      stub_group_wikis(true)
    end

    it 'rich_text_editor/integration/group_autocomplete_members.json' do
      get members_group_autocomplete_sources_path(group, type: 'Wiki', type_id: group_wiki_page.slug)

      expect(response).to have_gitlab_http_status(:ok)
    end

    context 'with a member with a long name' do
      let_it_be(:long_name_member) { create(:user, name: 'ReallyLongUsername1234567890') }

      before_all do
        group.add_developer(long_name_member)
      end

      it 'rich_text_editor/integration/group_autocomplete_members_long_name.json' do
        get members_group_autocomplete_sources_path(group, type: 'Wiki', type_id: group_wiki_page.slug)

        expect(response).to have_gitlab_http_status(:ok)
        expect(Gitlab::Json::SafeParser.parse(response.body).pluck('name')).to include('ReallyLongUsername1234567890')
      end
    end

    it 'rich_text_editor/integration/group_autocomplete_labels.json' do
      get labels_group_autocomplete_sources_path(group, type: 'Wiki', type_id: group_wiki_page.slug)

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'rich_text_editor/integration/group_autocomplete_milestones.json' do
      get milestones_group_autocomplete_sources_path(group)

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'rich_text_editor/integration/group_autocomplete_issues.json' do
      get issues_group_autocomplete_sources_path(group)

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'rich_text_editor/integration/group_autocomplete_merge_requests.json' do
      get merge_requests_group_autocomplete_sources_path(group)

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'rich_text_editor/integration/group_autocomplete_wikis.json' do
      get wikis_group_autocomplete_sources_path(group)

      expect(response).to have_gitlab_http_status(:ok)
    end
  end

  describe 'wiki preview_markdown' do
    include WikiHelpers

    let(:preview_params) { { render_quick_actions: 'false', no_header_anchors: 'false' } }
    let(:snippets) do
      [
        'Example',
        *['@a', '@abc', '@abc123', '@abfoo', '#1', '!1', '%"My Cool Milestone"']
          .map { |reference| reference_lookup(reference) }
      ]
    end

    let(:preview_path) { wiki_page_path(page.wiki, page, action: :preview_markdown) }
    let(:previews) { {} }
    let(:response) { { path: preview_path, params: preview_params, previews: previews }.to_json }

    before do
      stub_group_wikis(true)
    end

    context 'with a project wiki page' do
      let(:page) { wiki_page }

      it 'rich_text_editor/integration/preview_markdown_project_wiki.json' do
        expect_previews_recorded("#{preview_path}?#{preview_params.to_query}", as: nil)
      end
    end

    context 'with a group wiki page' do
      let(:page) { group_wiki_page }
      let(:snippets) { [*super(), *%w[cool-project!1 cool-project#1].map { |reference| reference_lookup(reference) }] }

      it 'rich_text_editor/integration/preview_markdown_group_wiki.json' do
        expect_previews_recorded("#{preview_path}?#{preview_params.to_query}", as: nil)
      end
    end
  end

  describe 'wiki pages' do
    include WikiHelpers

    before do
      stub_group_wikis(true)
    end

    it 'rich_text_editor/integration/project_wiki_page.html' do
      get project_wiki_path(project, wiki_page.slug)

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'rich_text_editor/integration/group_wiki_page.html' do
      get group_wiki_path(group, group_wiki_page.slug)

      expect(response).to have_gitlab_http_status(:ok)
    end
  end

  describe 'wiki autocomplete data sources' do
    include WikiHelpers

    let(:data_sources) { {} }
    let(:response) { data_sources.to_json }

    before do
      stub_group_wikis(true)
    end

    def expect_data_sources_recorded(path, controller_class)
      allow_next_instance_of(controller_class.view_context_class) do |view|
        allow(view).to receive(:autocomplete_data_sources).and_wrap_original do |method, *args|
          method.call(*args).tap { |sources| data_sources.merge!(sources) }
        end
      end

      get path

      expect(integration_session.response).to have_gitlab_http_status(:ok)
      expect(data_sources).not_to be_empty
    end

    it 'rich_text_editor/integration/project_wiki_autocomplete_sources.json' do
      expect_data_sources_recorded(project_wiki_path(project, wiki_page.slug), Projects::WikisController)
    end

    it 'rich_text_editor/integration/group_wiki_autocomplete_sources.json' do
      expect_data_sources_recorded(group_wiki_path(group, group_wiki_page.slug), Groups::WikisController)
    end
  end

  describe 'uploads' do
    it 'rich_text_editor/integration/upload_sample_pdf.json' do
      post project_uploads_path(project, format: :json),
        params: { file: fixture_file_upload('spec/fixtures/sample.pdf', 'application/pdf') }

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'rich_text_editor/integration/upload_big_image.json' do
      post project_uploads_path(project, format: :json),
        params: { file: fixture_file_upload('spec/fixtures/big-image.png', 'image/png') }

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'rich_text_editor/integration/upload_video_sample.json' do
      post project_uploads_path(project, format: :json),
        params: { file: fixture_file_upload('spec/fixtures/video_sample.mp4', 'video/mp4') }

      expect(response).to have_gitlab_http_status(:ok)
    end
  end
end
