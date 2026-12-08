# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Search::ProjectService, feature_category: :global_search do
  include SearchResultHelpers
  include ProjectHelpers
  include UserHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :public) }

  before do
    stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)
  end

  context 'when a single project provided' do
    it_behaves_like 'EE search service shared examples', ::Gitlab::ProjectSearchResults,
      ::Search::Elastic::ProjectSearchResults do
      let_it_be(:scope) { create(:project) }

      let(:user) { scope.first_owner }
      let(:service) { described_class.new(user, scope, params) }
    end
  end

  describe '#search_type' do
    let(:service) { described_class.new(user, project, scope: scope) }

    subject(:search_type) { service.search_type }

    where(:use_zoekt, :use_elasticsearch, :scope, :elasticsearch_code_scope_setting, :expected_type) do
      true   | true  | 'blobs'  | false | 'zoekt'
      false  | true  | 'blobs'  | false | 'basic'
      false  | false | 'blobs'  | false | 'basic'
      true   | true  | 'issues' | false | 'advanced'
      true   | false | 'issues' | false | 'basic'
      true   | true  | 'blobs'  | true  | 'zoekt'
      false  | true  | 'blobs'  | true  | 'advanced'
      false  | false | 'blobs'  | true  | 'basic'
      true   | true  | 'issues' | true  | 'advanced'
      true   | false | 'issues' | true  | 'basic'
    end

    with_them do
      before do
        allow(service).to receive_messages(scope: scope, use_zoekt?: use_zoekt, use_elasticsearch?: use_elasticsearch)
        stub_ee_application_setting(elasticsearch_code_scope: elasticsearch_code_scope_setting)
      end

      it { is_expected.to eq(expected_type) }

      context 'when use_default_branch? is false' do
        before do
          allow(service).to receive(:use_default_branch?).and_return(false)
        end

        it { is_expected.to eq('basic') }
      end

      %w[basic advanced zoekt].each do |search_type|
        context "with search_type param #{search_type}" do
          let(:service) { described_class.new(user, project, { scope: scope, search_type: search_type }) }

          it { is_expected.to eq(search_type) }
        end
      end
    end
  end

  describe '#elasticsearchable_scope' do
    let(:service) { described_class.new(user, project, scope: scope) }
    let(:scope) { 'blobs' }

    it 'is set to project' do
      expect(service.elasticsearchable_scope).to eq(project)
    end

    context 'when the scope is users' do
      let(:scope) { 'users' }

      it 'is nil' do
        expect(service.elasticsearchable_scope).to be_nil
      end
    end
  end

  context 'when searching with Zoekt', :zoekt_settings_enabled do
    let_it_be_with_reload(:project) { create(:project, :public) }

    let(:service) do
      described_class.new(
        (anonymous_user ? nil : user),
        project,
        search: 'foobar',
        scope: scope,
        advanced_search: advanced_search,
        source: source
      )
    end

    let_it_be(:zoekt_nodes_list) { create_list(:zoekt_node, 2) }
    let(:zoekt_nodes) { Search::Zoekt::Node.id_in(zoekt_nodes_list) }
    let(:search_code_with_zoekt) { true }
    let(:scope) { 'blobs' }
    let(:advanced_search) { nil }
    let(:anonymous_user) { false }
    let(:source) { nil }

    before_all do
      zoekt_ensure_namespace_indexed!(project.root_namespace)
    end

    before do
      allow(project).to receive(:search_code_with_zoekt?).and_return(search_code_with_zoekt)
      allow(service).to receive(:zoekt_nodes).and_return zoekt_nodes
    end

    it 'searches with Zoekt' do
      expect(service.use_zoekt?).to be(true)
      expect(service.search_type).to eq('zoekt')
      expect(service.zoekt_searchable_scope).to eq(project)
      expect(service.execute).to be_kind_of(::Search::Zoekt::SearchResults)
    end

    context 'when advanced search is disabled' do
      before do
        stub_ee_application_setting(elasticsearch_search: false, elasticsearch_indexing: false)
      end

      it 'returns a Search::Zoekt::SearchResults' do
        expect(service.use_zoekt?).to be(true)
        expect(service.zoekt_searchable_scope).to eq(project)
        expect(service.execute).to be_kind_of(::Search::Zoekt::SearchResults)
      end
    end

    context 'when project does not have Zoekt enabled' do
      let(:search_code_with_zoekt) { false }

      it 'does not search with Zoekt' do
        expect(service.use_zoekt?).to be(false)
        expect(service.execute).not_to be_kind_of(::Search::Zoekt::SearchResults)
      end

      it 'does not queue indexing' do
        expect(::Search::Zoekt::FallbackIndexingTaskWorker).not_to receive(:perform_async)

        service.use_zoekt?
      end
    end

    context 'when no Zoekt node has the project' do
      let(:zoekt_nodes) { Search::Zoekt::Node.none }

      before do
        allow(project).to receive(:empty_repo?).and_return(false)
      end

      it 'falls back and queues indexing once' do
        expect(::Search::Zoekt::FallbackIndexingTaskWorker).to receive(:perform_async).with(project.id).once

        expect(service.use_zoekt?).to be(false)
        expect(service.search_type).not_to eq('zoekt')
      end

      it 'queues indexing in the organization context of the project' do
        expect(::Search::Zoekt::FallbackIndexingTaskWorker).to receive(:perform_async).with(project.id) do
          expect(Gitlab::ApplicationContext.current).to include(
            'meta.project' => project.full_path,
            'meta.organization_id' => project.organization_id
          )
        end

        service.use_zoekt?
      end

      it 'logs the queued indexing' do
        allow(::Search::Zoekt::FallbackIndexingTaskWorker).to receive(:perform_async).and_return('jid')
        logger = ::Search::Zoekt::Logger.build
        allow(::Search::Zoekt::Logger).to receive(:build).and_return(logger)

        expect(logger).to receive(:info).with(hash_including(
          'message' => 'Queued indexing for project without Zoekt repository on search fallback',
          Labkit::Fields::GL_PROJECT_ID => project.id
        ))

        service.use_zoekt?
      end

      it 'does not log when the job was deduplicated' do
        allow(::Search::Zoekt::FallbackIndexingTaskWorker).to receive(:perform_async).and_return(nil)
        logger = ::Search::Zoekt::Logger.build
        allow(::Search::Zoekt::Logger).to receive(:build).and_return(logger)

        expect(logger).not_to receive(:info)

        service.use_zoekt?
      end

      context 'when the project already has a Zoekt repository' do
        before do
          index = Search::Zoekt::Index.find_by!(namespace_id: project.root_ancestor.id)
          create(:zoekt_repository, project: project, zoekt_index: index)
        end

        it 'does not queue indexing' do
          expect(::Search::Zoekt::FallbackIndexingTaskWorker).not_to receive(:perform_async)

          expect(service.use_zoekt?).to be(false)
        end
      end

      context 'when the only Zoekt repository of the project is in another root namespace' do
        before do
          create(:zoekt_repository, project: project, state: :ready)
        end

        it 'falls back and queues indexing', :aggregate_failures do
          expect(::Search::Zoekt::FallbackIndexingTaskWorker).to receive(:perform_async).with(project.id).once

          expect(service.use_zoekt?).to be(false)
        end
      end

      context 'when no replica of the root namespace is ready' do
        before do
          Search::Zoekt::Replica.for_namespace(project.root_ancestor.id).update_all(state: :pending)
        end

        it 'does not queue indexing' do
          expect(::Search::Zoekt::FallbackIndexingTaskWorker).not_to receive(:perform_async)

          expect(service.use_zoekt?).to be(false)
        end
      end

      context 'when the project repository is empty' do
        before do
          allow(project).to receive(:empty_repo?).and_return(true)
        end

        it 'searches with Zoekt and returns no results without queueing indexing', :aggregate_failures do
          expect(::Search::Zoekt::FallbackIndexingTaskWorker).not_to receive(:perform_async)
          expect(::Gitlab::Search::Zoekt::Client).not_to receive(:search)

          expect(service.use_zoekt?).to be(true)
          expect(service.search_type).to eq('zoekt')
          results = service.execute
          expect(results).to be_kind_of(::Search::Zoekt::SearchResults)
          expect(results.formatted_count('blobs')).to eq('0')
          expect(results.objects('blobs')).to be_empty
          expect(results.failed?).to be(false)
        end

        context 'when zoekt_search_empty_repo_without_fallback is disabled' do
          before do
            stub_feature_flags(zoekt_search_empty_repo_without_fallback: false)
          end

          it 'falls back without queueing indexing', :aggregate_failures do
            expect(::Search::Zoekt::FallbackIndexingTaskWorker).not_to receive(:perform_async)

            expect(service.use_zoekt?).to be(false)
            expect(service.search_type).not_to eq('zoekt')
          end
        end
      end

      context 'when Zoekt indexing is not enabled' do
        before do
          allow(::Search::Zoekt).to receive(:licensed_and_indexing_enabled?).and_return(false)
        end

        it 'does not queue the fallback indexing worker' do
          expect(::Search::Zoekt::FallbackIndexingTaskWorker).not_to receive(:perform_async)

          expect(service.use_zoekt?).to be(false)
        end
      end
    end

    context 'when project is archived' do
      it 'sends include_archived as true and exclude_forks filters as false' do
        project.update!(archived: true)

        expect(service.use_zoekt?).to be(true)
        expect(service.zoekt_searchable_scope).to eq(project)
        expect(Search::Zoekt::SearchResults).to receive(:new).with(
          user,
          'foobar',
          nil,
          hash_including(filters: { include_archived: true, exclude_forks: false })
        ).and_call_original
        result = service.execute
        expect(result).to be_kind_of(::Search::Zoekt::SearchResults)
      end
    end

    context 'when num_context_lines is requested' do
      let(:service) do
        described_class.new(user, project, search: 'foobar', scope: scope, num_context_lines: 7)
      end

      it 'forwards the value to the search results' do
        expect(Search::Zoekt::SearchResults).to receive(:new).with(
          user,
          'foobar',
          nil,
          hash_including(filters: hash_including(num_context_lines: 7))
        ).and_call_original

        expect(service.execute).to be_kind_of(::Search::Zoekt::SearchResults)
      end
    end

    context 'when scope is not blobs' do
      let(:scope) { 'work_items' }

      it 'does not search with Zoekt' do
        expect(service.search_type).not_to eq('zoekt')
        expect(service.execute).not_to be_kind_of(::Search::Zoekt::SearchResults)
      end
    end

    context 'when basic search is requested' do
      let(:service) do
        described_class.new(
          (anonymous_user ? nil : user),
          project,
          search: 'foobar',
          scope: scope,
          advanced_search: advanced_search,
          search_type: 'basic',
          source: source
        )
      end

      it 'does not search with Zoekt' do
        expect(service.search_type).to eq('basic')
        expect(service.execute).not_to be_kind_of(::Search::Zoekt::SearchResults)
      end
    end

    context 'when anonymous user' do
      let(:anonymous_user) { true }

      it 'searches with Zoekt' do
        expect(service.use_zoekt?).to be(true)
        expect(service.zoekt_searchable_scope).to eq(project)
        expect(service.execute).to be_kind_of(::Search::Zoekt::SearchResults)
      end
    end

    context 'when search comes from API' do
      let(:source) { 'api' }

      it 'searches with Zoekt' do
        expect(service.use_zoekt?).to be(true)
        expect(service.execute).to be_kind_of(::Search::Zoekt::SearchResults)
      end
    end
  end

  context 'with default branch support' do
    let_it_be(:scope) { create(:project) }

    let(:user) { scope.owner }
    let(:service) { described_class.new(user, scope, params) }

    describe '#use_default_branch?' do
      subject { service.use_default_branch? }

      context 'when repository_ref param is blank' do
        let(:params) { { search: '*' } }

        it { is_expected.to be_truthy }
      end

      context 'when repository_ref param provided' do
        let(:params) { { search: '*', scope: search_scope, repository_ref: 'test' } }

        where(:search_scope, :default_branch_given, :use_default_branch) do
          'work_items'      | true   | true
          'work_items'      | false  | true
          'merge_requests'  | true   | true
          'merge_requests'  | false  | true
          'notes'           | true   | true
          'notes'           | false  | true
          'milestones'      | true   | true
          'milestones'      | false  | true
          'blobs'           | true   | true
          'blobs'           | false  | false
          'wiki_blobs'      | true   | true
          'wiki_blobs'      | false  | false
          'commits'         | true   | true
          'commits'         | false  | false
        end

        with_them do
          before do
            allow(scope).to receive(:root_ref?).and_return(default_branch_given)
          end

          it { is_expected.to eq(use_default_branch) }
        end
      end
    end

    describe '#execute' do
      let(:params) { { search: '*' } }

      subject { service.execute }

      it 'returns Elastic results when searching non-default branch' do
        expect(service).to receive(:use_default_branch?).and_return(true)

        is_expected.to be_a(::Search::Elastic::ProjectSearchResults)
      end

      it 'returns ordinary results when searching non-default branch' do
        expect(service).to receive(:use_default_branch?).and_return(false)

        is_expected.to be_a(::Gitlab::ProjectSearchResults)
      end
    end
  end

  context 'for sorting', :elastic_delete_by_query do
    context 'with issues' do
      let(:scope) { 'issues' }

      let_it_be(:old_result) { create(:work_item, project: project, title: 'sorted old', created_at: 1.month.ago) }
      let_it_be(:new_result) { create(:work_item, project: project, title: 'sorted recent', created_at: 1.day.ago) }
      let_it_be(:very_old_result) do
        create(:work_item, project: project, title: 'sorted very old', created_at: 1.year.ago)
      end

      let_it_be(:old_updated) { create(:work_item, project: project, title: 'updated old', updated_at: 1.month.ago) }
      let_it_be(:new_updated) { create(:work_item, project: project, title: 'updated recent', updated_at: 1.day.ago) }
      let_it_be(:very_old_updated) do
        create(:work_item, project: project, title: 'updated very old', updated_at: 1.year.ago)
      end

      before do
        Elastic::ProcessInitialBookkeepingService.track!(
          old_result,
          new_result,
          very_old_result,
          old_updated,
          new_updated,
          very_old_updated
        )
        ensure_elasticsearch_index!
      end

      include_examples 'search results sorted' do
        let(:results_created) { described_class.new(nil, project, search: 'sorted', sort: sort).execute }
        let(:results_updated) { described_class.new(nil, project, search: 'updated', sort: sort).execute }
      end
    end

    context 'with merge requests' do
      let(:scope) { 'merge_requests' }

      let_it_be(:old_result) do
        create(
          :merge_request,
          :opened,
          source_project: project,
          source_branch: 'old-1',
          title: 'sorted old',
          created_at: 1.month.ago
        )
      end

      let_it_be(:new_result) do
        create(
          :merge_request,
          :opened,
          source_project: project,
          source_branch: 'new-1',
          title: 'sorted recent',
          created_at: 1.day.ago
        )
      end

      let_it_be(:very_old_result) do
        create(
          :merge_request,
          :opened,
          source_project: project,
          source_branch: 'very-old-1',
          title: 'sorted very old',
          created_at: 1.year.ago
        )
      end

      let_it_be(:old_updated) do
        create(
          :merge_request,
          :opened,
          source_project: project,
          source_branch: 'updated-old-1',
          title: 'updated old',
          updated_at: 1.month.ago
        )
      end

      let_it_be(:new_updated) do
        create(
          :merge_request,
          :opened,
          source_project: project,
          source_branch: 'updated-new-1',
          title: 'updated recent',
          updated_at: 1.day.ago
        )
      end

      let_it_be(:very_old_updated) do
        create(
          :merge_request,
          :opened,
          source_project: project,
          source_branch: 'updated-very-old-1',
          title: 'updated very old',
          updated_at: 1.year.ago
        )
      end

      before do
        Elastic::ProcessInitialBookkeepingService.track!(
          old_result,
          new_result,
          very_old_result,
          old_updated,
          new_updated,
          very_old_updated
        )
        ensure_elasticsearch_index!
      end

      include_examples 'search results sorted' do
        let(:results_created) { described_class.new(nil, project, search: 'sorted', sort: sort).execute }
        let(:results_updated) { described_class.new(nil, project, search: 'updated', sort: sort).execute }
      end
    end
  end

  describe '#scope' do
    subject(:service) { described_class.new(user, project, scope: scope) }

    context 'when no scope is passed' do
      let(:scope) { nil }

      it 'returns the first allowed scope which the user has permission for' do
        first_allowed_scope = service.allowed_scopes.first

        expect(service.scope).to eq(first_allowed_scope)
      end

      context 'and there is a default scope set' do
        before do
          stub_application_setting(default_search_scope: 'work_items')
        end

        it 'returns the default scope' do
          expect(service.scope).to eq('work_items')
        end

        context 'when user does not have permission for the scope' do
          it 'chooses the first allowed scope which the user has permission for' do
            allow(Ability).to receive(:allowed?).and_call_original
            allow(Ability).to receive(:allowed?).with(user, :read_work_item, project).and_return(false)

            first_allowed_scope = service.allowed_scopes.first

            expect(service.scope).to eq(first_allowed_scope)
          end
        end

        context 'when default scope is not included in allowed_scopes' do
          before do
            # projects scope not allowed in project searches
            stub_application_setting(default_search_scope: 'projects')
          end

          it 'chooses the first allowed scope' do
            first_allowed_scope = service.allowed_scopes.first

            expect(service.scope).to eq(first_allowed_scope)
          end
        end
      end
    end

    context 'when scope passed is included in allowed_scopes' do
      let(:scope) { 'work_items' }

      it 'returns that scope' do
        expect(service.scope).to eq('work_items')
      end

      context 'when user does not have permission for the scope' do
        it 'chooses the first allowed scope which the user has permission for' do
          allow(Ability).to receive(:allowed?).and_call_original
          allow(Ability).to receive(:allowed?).with(user, :read_work_item, project).and_return(false)
          allow(Ability).to receive(:allowed?).with(user, :read_code, project).and_return(false)

          expect(service.scope).to eq('merge_requests')
        end
      end
    end

    context 'when scope passed is not included in allowed_scopes' do
      let(:scope) { 'epics' }

      it 'chooses the first allowed scope which the user has permission for' do
        first_allowed_scope = service.allowed_scopes.first

        expect(service.scope).to eq(first_allowed_scope)
      end
    end
  end

  describe '#zoekt_nodes' do
    subject(:service) { described_class.new(user, project, scope: 'blobs') }

    it 'calls on Node.searchable_for_project with the project root namespace' do
      expect(Search::Zoekt::Node).to receive(:searchable_for_project)
        .with(project, root_namespace_id: project.root_ancestor.id).and_return(:result)
      expect(service.zoekt_nodes).to eq(:result)
    end

    context 'when the only ready copy of the repository is in another root namespace' do
      let_it_be(:other_namespace_index) { create(:zoekt_index) }

      before do
        create(:zoekt_repository, project: project, zoekt_index: other_namespace_index, state: :ready)
      end

      it 'has no node available for search', :aggregate_failures do
        expect(other_namespace_index.namespace_id).not_to eq(project.root_ancestor.id)
        expect(service.zoekt_nodes).to be_empty
      end
    end
  end

  describe '#search_level' do
    it 'returns project' do
      expect(described_class.new(user, project, scope: 'notes').search_level).to eq :project
    end
  end

  describe 'issues search', :elastic_delete_by_query do
    let_it_be(:issue) { create(:issue, project: project, title: 'Hello world, here I am!') }
    let_it_be(:note) { create(:note_on_issue, note: 'Goodbye moon', noteable: issue, project: issue.project) }

    let(:service) { described_class.new(user, project, search: 'Goodbye').execute }

    before do
      Elastic::ProcessInitialBookkeepingService.track!(issue, note)
      ensure_elasticsearch_index!
    end

    subject(:issues) { service.objects('issues') }

    it 'return the issue when searching with note text' do
      expect(issues).to contain_exactly(issue)
      expect(service.issues_count).to eq 1
    end
  end
end
