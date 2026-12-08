# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'getting a project wiki pages list', feature_category: :wiki do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:user) }
  let_it_be(:project, freeze: false) { create(:project, :private, developers: current_user) }
  let_it_be(:wiki, freeze: false) { project.wiki }

  let_it_be(:wiki_pages, freeze: false) do
    %w[apple banana].map { |title| create(:wiki_page, wiki: wiki, title: title) }
  end

  let(:query) do
    graphql_query_for(
      :project,
      { full_path: project.full_path },
      query_nodes(:wiki_pages, 'title', args: { first: 1 }, include_pagination_info: true)
    )
  end

  # Guards that the `wiki_pages` field on ProjectType is wired with the forward-only
  # externally-paginated connection extension. Without it, `first` never reaches the resolver,
  # so it fetches all pages and reports `hasNextPage: false`, failing this example.
  it 'paginates through the connection extension' do
    post_graphql(query, current_user: current_user)

    expect(graphql_errors).to be_nil
    expect(graphql_data_at(:project, :wiki_pages, :nodes).size).to eq(1)
    expect(graphql_data_at(:project, :wiki_pages, :page_info, :has_next_page)).to be(true)
  end

  it 'returns the total number of pages' do
    count_query = graphql_query_for(
      :project,
      { full_path: project.full_path },
      query_graphql_field(:wiki_pages, { first: 1 }, 'count')
    )

    post_graphql(count_query, current_user: current_user)

    expect(graphql_errors).to be_nil
    expect(graphql_data_at(:project, :wiki_pages, :count)).to eq(2)
  end

  it 'returns the total number of pages when no page is requested' do
    count_query = graphql_query_for(
      :project,
      { full_path: project.full_path },
      query_graphql_field(:wiki_pages, { first: 0 }, 'count')
    )

    post_graphql(count_query, current_user: current_user)

    expect(graphql_errors).to be_nil
    expect(graphql_data_at(:project, :wiki_pages, :count)).to eq(2)
  end

  context 'when the wiki has no repository' do
    let_it_be(:wikiless_project) { create(:project, :private, developers: current_user) }

    it 'returns no pages without creating the wiki repository' do
      post_graphql(
        graphql_query_for(:project, { full_path: wikiless_project.full_path },
          query_graphql_field(:wiki_pages, { first: 1 }, 'count nodes { slug }')),
        current_user: current_user
      )

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:project, :wiki_pages)).to eq('count' => 0, 'nodes' => [])
      expect(wikiless_project.wiki.repository.exists?).to be(false)
    end
  end

  it 'lists the pages once for both the nodes and the count, however often it is requested' do
    expect(Wiki).to receive(:for_container).and_wrap_original do |original, *args|
      original.call(*args).tap do |wiki|
        expect(wiki).to receive(:list_pages).once.and_call_original
      end
    end

    post_graphql(
      graphql_query_for(
        :project,
        { full_path: project.full_path },
        query_graphql_field(:wiki_pages, { first: 1 }, 'first: count second: count')
      ),
      current_user: current_user
    )

    expect(graphql_errors).to be_nil
    expect(graphql_data_at(:project, :wiki_pages)).to include('first' => 2, 'second' => 2)
  end

  it 'resolves versions for only one wiki page per request' do
    versions_query = graphql_query_for(
      :project,
      { full_path: project.full_path },
      query_nodes(:wiki_pages, query_nodes(:versions, 'sha'))
    )

    post_graphql(versions_query, current_user: current_user)

    expect_graphql_errors_to_include('"versions" field can be requested only for 1 WikiPage(s) at a time.')
  end

  it 'returns nil for a user who cannot read the wiki' do
    post_graphql(query, current_user: create(:user))

    expect(graphql_data_at(:project, :wiki_pages)).to be_nil
  end

  context 'with the last version and comment count' do
    let(:query) do
      graphql_query_for(
        :project,
        { full_path: project.full_path },
        query_nodes(:wiki_pages, <<~FIELDS)
          slug
          userNotesCount
          lastVersion { sha authorName author { username } }
        FIELDS
      )
    end

    let(:last_commits) do
      wiki_pages.to_h { |page| [page.slug, wiki.repository.last_commit_for_path(wiki.default_branch, page.path)] }
    end

    before do
      meta = wiki_pages.first.find_or_create_meta
      create_list(:note_on_wiki_page, 2, noteable: meta, project: project)
      create(:note_on_wiki_page, noteable: meta, project: project, system: true)
    end

    it 'returns the last version and the number of user comments of each page' do
      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:project, :wiki_pages, :nodes)).to eq(
        wiki_pages.map do |page|
          commit = last_commits[page.slug]

          {
            'slug' => page.slug,
            'userNotesCount' => page == wiki_pages.first ? 2 : 0,
            'lastVersion' => {
              'sha' => commit.sha,
              'authorName' => commit.author_name,
              'author' => commit.author && { 'username' => commit.author.username }
            }
          }
        end
      )
    end

    it 'loads the last versions of all listed pages in one batch' do
      expect_next_instance_of(ProjectWiki) do |instance|
        expect(instance).to receive(:last_commits_for_pages).once.and_call_original
      end
      allow(Gitlab::GitalyClient).to receive(:call).and_call_original
      expect(Gitlab::GitalyClient).not_to receive(:call)
        .with(anything, :commit_service, :last_commit_for_path, any_args)

      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
    end

    it 'looks up the last version of a page beyond the batch window on its own' do
      expected_shas = wiki_pages.map { |page| last_commits[page.slug].sha }
      stub_const('Resolvers::Wikis::WikiPagesResolver::LAST_COMMITS_WINDOW', 1)
      allow(Gitlab::GitalyClient).to receive(:call).and_call_original

      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:project, :wiki_pages, :nodes, :last_version, :sha)).to eq(expected_shas)
      expect(Gitlab::GitalyClient).to have_received(:call)
        .with(anything, :commit_service, :last_commit_for_path, any_args).at_least(:once)
    end

    it 'looks up the last version of a page that the batch did not return' do
      allow(Wiki).to receive(:for_container).and_wrap_original do |original, *args|
        original.call(*args).tap do |wiki|
          allow(wiki).to receive(:last_commits_for_pages).and_return({})
        end
      end

      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:project, :wiki_pages, :nodes, :last_version, :sha))
        .to eq(wiki_pages.map { |page| last_commits[page.slug].sha })
    end

    it 'loads the last versions in one batch even when they are not requested' do
      expect_next_instance_of(ProjectWiki) do |instance|
        expect(instance).to receive(:last_commits_for_pages).once.and_call_original
      end
      allow(Gitlab::GitalyClient).to receive(:call).and_call_original
      expect(Gitlab::GitalyClient).not_to receive(:call)
        .with(anything, :commit_service, :last_commit_for_path, any_args)

      post_graphql(
        graphql_query_for(:project, { full_path: project.full_path }, query_nodes(:wiki_pages, 'slug')),
        current_user: current_user
      )

      expect(graphql_errors).to be_nil
    end
  end

  describe 'N+1 queries for the page details' do
    let_it_be(:details_project, freeze: false) { create(:project, :private, developers: current_user) }

    def create_page_by_new_author(title)
      author = create(:user, developer_of: details_project)
      page = create(:wiki_page, wiki: Wiki.for_container(details_project, author), title: title)
      create(:note_on_wiki_page, noteable: page.find_or_create_meta, project: details_project)
    end

    def query_count(fields)
      query = graphql_query_for(:project, { full_path: details_project.full_path }, query_nodes(:wiki_pages, fields))
      post_graphql(query, current_user: current_user)

      ActiveRecord::QueryRecorder.new(skip_cached: false) { post_graphql(query, current_user: current_user) }.count
    end

    def details_query_overhead
      query_count('slug userNotesCount lastVersion { authorName author { id name webPath } }') - query_count('slug')
    end

    it 'loads the comment counts and authors in a fixed number of queries' do
      create_page_by_new_author('apple')
      control = details_query_overhead

      create_page_by_new_author('banana')
      create_page_by_new_author('cherry')

      expect(details_query_overhead).to be <= control
    end
  end

  context 'with sort and filter arguments' do
    let_it_be(:sorted_project, freeze: false) { create(:project, :private, developers: current_user) }

    let_it_be(:pages, freeze: false) do
      %w[apple banana templates/note].map { |title| create(:wiki_page, wiki: sorted_project.wiki, title: title) }
    end

    let(:args) { { first: 2, sort: :PATH_DESC, filter: :PAGES } }

    let(:query) do
      graphql_query_for(
        :project,
        { full_path: sorted_project.full_path },
        query_nodes(:wiki_pages, 'slug', args: args)
      )
    end

    it 'returns the filtered pages in the requested order' do
      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:project, :wiki_pages, :nodes, :slug)).to eq(%w[banana apple])
    end

    it 'counts only the filtered pages' do
      post_graphql(
        graphql_query_for(
          :project,
          { full_path: sorted_project.full_path },
          query_graphql_field(:wiki_pages, { first: 1, sort: :PATH_DESC, filter: :PAGES }, 'count')
        ),
        current_user: current_user
      )

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:project, :wiki_pages, :count)).to eq(2)
    end

    context 'when sort is null' do
      let(:args) { { sort: nil } }

      it 'returns an error' do
        post_graphql(query, current_user: current_user)

        expect_graphql_errors_to_include('sort can\'t be null')
      end
    end

    it 'returns nil for a user who cannot read the wiki' do
      post_graphql(query, current_user: create(:user))

      expect(graphql_data_at(:project, :wiki_pages)).to be_nil
    end

    describe 'query complexity' do
      def complexity(wiki_args, selection)
        calculate_query_complexity(
          graphql_query_for(:project, { full_path: sorted_project.full_path },
            query_graphql_field(:wiki_pages, wiki_args, selection))
        )
      end

      it 'charges a count with the default sort and filter like a filtered list' do
        expect(complexity({ first: 1 }, 'count')).to eq(complexity({ first: 1, filter: :PAGES }, 'count'))
        expect(complexity({ first: 1 }, 'count')).to be > complexity({ first: 1 }, 'nodes { slug }')
      end

      it 'does not charge a filtered list again for its count' do
        extra = complexity({ first: 1, filter: :PAGES }, 'count nodes { slug }') -
          complexity({ first: 1, filter: :PAGES }, 'nodes { slug }')

        expect(extra).to be < Resolvers::Wikis::WikiPagesResolver::FULL_LIST_COMPLEXITY
      end
    end

    context 'when aliasing the field many times' do
      let(:selection) { 'nodes { slug }' }
      let(:aliased_query) do
        fields = Array.new(10) do |i|
          "pages#{i}: #{query_graphql_field(:wiki_pages, wiki_args, selection)}"
        end

        graphql_query_for(:project, { full_path: sorted_project.full_path }, fields.join("\n"))
      end

      context 'with the default sort and filter' do
        let(:wiki_args) { { first: 1 } }

        it 'runs the query' do
          post_graphql(aliased_query, current_user: current_user)

          expect(graphql_errors).to be_nil
        end
      end

      context 'with a non-default sort or filter' do
        let(:wiki_args) { { first: 1, filter: :PAGES } }

        it 'rejects the query as too complex' do
          post_graphql(aliased_query, current_user: current_user)

          expect_graphql_errors_to_include(/which exceeds max complexity/)
        end
      end

      context 'with the count selected' do
        let(:wiki_args) { { first: 1 } }
        let(:selection) { 'count' }

        it 'rejects the query as too complex' do
          post_graphql(aliased_query, current_user: current_user)

          expect_graphql_errors_to_include(/which exceeds max complexity/)
        end
      end
    end
  end
end
