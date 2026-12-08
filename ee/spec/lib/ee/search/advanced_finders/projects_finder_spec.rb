# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::Search::AdvancedFinders::ProjectsFinder, :elastic_helpers, feature_category: :global_search do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:user) { create(:user) }

  let(:params) { { search: 'test' } }

  subject(:finder) { described_class.new(user, params) }

  describe '#use_elasticsearch_finder?' do
    before do
      stub_ee_application_setting(elasticsearch_search: true)
    end

    it 'is true for a plain search' do
      expect(finder.use_elasticsearch_finder?).to be(true)
    end

    context 'when advanced search is disabled' do
      before do
        stub_ee_application_setting(elasticsearch_search: false)
      end

      it 'is false' do
        expect(finder.use_elasticsearch_finder?).to be(false)
      end
    end

    context 'when indexing is paused' do
      before do
        stub_ee_application_setting(elasticsearch_indexing: true, advanced_search_indexing_paused: true)
      end

      it 'is false' do
        expect(finder.use_elasticsearch_finder?).to be(false)
      end
    end

    context 'without a search term' do
      let(:params) { {} }

      it 'is false, because an unfiltered listing exceeds the result limit' do
        expect(finder.use_elasticsearch_finder?).to be(false)
      end
    end

    context 'when the request is anonymous' do
      subject(:finder) { described_class.new(nil, params) }

      it 'is eligible while anonymous search is allowed' do
        expect(finder.use_elasticsearch_finder?).to be(true)
      end

      context 'and disable_anonymous_project_search is on' do
        before do
          stub_feature_flags(disable_anonymous_project_search: true)
        end

        it 'declines rather than re-enabling a search the ops flag turned off' do
          expect(finder.use_elasticsearch_finder?).to be(false)
        end
      end
    end

    context 'with active, before its backfill has finished' do
      before do
        set_elasticsearch_migration_to(:backfill_active_on_projects, including: false)
      end

      it 'declines, because documents written before the backfill carry no active field' do
        expect(described_class.new(user, search: 'test', active: true).use_elasticsearch_finder?).to be(false)
      end

      it 'stays eligible when active is not requested' do
        expect(described_class.new(user, search: 'test').use_elasticsearch_finder?).to be(true)
      end
    end

    context 'with active, once the backfill has finished' do
      before do
        set_elasticsearch_migration_to(:backfill_active_on_projects)
      end

      it 'is eligible' do
        expect(described_class.new(user, search: 'test', active: true).use_elasticsearch_finder?).to be(true)
      end

      it 'maps it onto the option by_active reads' do
        finder = described_class.new(user, search: 'test', active: false)

        expect(finder.send(:search_options)[:active]).to be(false)
      end
    end

    describe 'filters the index cannot express' do
      # archived and non_archived are not in ALLOWED_ES_FILTERS yet, even though the
      # indexed archived field is already ancestor-aware.
      where(:extra_params) do
        [
          [{ archived: true }],
          [{ non_archived: true }],
          [{ topic: %w[rails] }],
          [{ not_aimed_for_deletion: true }],
          [{ repository_storage: 'default' }],
          # ProjectsFinder has no :ids param, so Elasticsearch narrowing by it would
          # return a different set than PostgreSQL for the same request.
          [{ ids: [1, 2] }],
          [{ id_after: 1 }],
          [{ id_before: 99 }],
          # The indexed last_activity_at lags the column: activity updates skip callbacks.
          [{ last_activity_after: 1.day.ago }],
          [{ last_activity_before: Time.current }],
          # A relation bound is applied by PostgreSQL before filtering. Elasticsearch has
          # no equivalent yet, so it must decline rather than search a wider set.
          [{ project_ids_relation: Project.all }]
        ]
      end

      with_them do
        it 'declines, leaving the request on PostgreSQL' do
          combined = described_class.new(user, params.merge(extra_params))

          expect(combined.use_elasticsearch_finder?).to be(false)
        end
      end
    end

    describe 'filters the index can express' do
      where(:extra_params) do
        [
          [{ visibility_level: Gitlab::VisibilityLevel::PUBLIC }],
          [{ language_name: 'Ruby' }]
        ]
      end

      with_them do
        it 'stays eligible' do
          combined = described_class.new(user, params.merge(extra_params))

          expect(combined.use_elasticsearch_finder?).to be(true)
        end
      end
    end

    describe 'params that do not narrow the query' do
      where(:extra_params, :eligible) do
        [
          [{ sort: 'name_asc' }, true],
          [{ search_namespaces: true }, true],
          [{ filter_expired_saml_session_projects: true }, true],
          [{ minimum_search_length: 3 }, false],
          [{ personal: false }, true],
          [{ owned: false }, true],
          [{ starred: false }, true],
          [{ membership: false }, true],
          [{ with_issues_enabled: false }, true],
          [{ topic: nil }, true],
          [{ personal: true }, false],
          [{ owned: true }, false],
          [{ starred: true }, false]
        ]
      end

      with_them do
        it 'ignores no-op values and honours real ones' do
          combined = described_class.new(user, params.merge(extra_params))

          expect(combined.use_elasticsearch_finder?).to be(eligible)
        end
      end
    end

    context 'with ActionController::Parameters' do
      let(:params) { ActionController::Parameters.new(search: 'test') }

      it 'reads the params without raising' do
        expect { finder.use_elasticsearch_finder? }.not_to raise_error
      end
    end
  end

  describe '#execute' do
    before do
      stub_ee_application_setting(elasticsearch_search: true)
    end

    context 'when Elasticsearch returns no hits' do
      it 'returns nil so PostgreSQL answers, rather than an empty relation' do
        allow(finder).to receive(:search).and_return([[], 0])

        expect(finder.execute).to be_nil
      end
    end

    context 'when the match set is larger than the result limit' do
      it 'returns nil, because the relation is sorted in PostgreSQL' do
        allow(finder).to receive(:search).and_return([[1], described_class::RESULT_LIMIT + 1])

        expect(finder.execute).to be_nil
      end
    end

    # The interceptor rewrites transport failures into plain StandardErrors, so a rescue
    # listing only the transport classes would let an outage 500 the listing.
    describe 'when Elasticsearch fails' do
      where(:error_class) do
        [
          [::Gitlab::Search::Client::ConnectionError],
          [::Gitlab::Search::Client::AuthorizationError],
          [::Elastic::TimeoutError],
          [::Elasticsearch::Transport::Transport::Error],
          [::Faraday::Error]
        ]
      end

      with_them do
        it 'falls back to PostgreSQL rather than raising', :aggregate_failures do
          allow(::Gitlab::Search::Client).to receive(:execute_search).and_raise(error_class, 'boom')
          allow(::Gitlab::ErrorTracking).to receive(:track_exception)

          result = nil
          expect { result = finder.execute }.not_to raise_error
          expect(result).to be_nil
          expect(::Gitlab::ErrorTracking).to have_received(:track_exception)
        end
      end
    end

    context 'when the search fails' do
      it 'returns nil' do
        allow(finder).to receive(:search).and_return(nil)

        expect(finder.execute).to be_nil
      end
    end

    context 'when Elasticsearch returns a complete match set' do
      let_it_be(:project) { create(:project) }

      # ids, not records: ProjectsFinder intersects them with its authorized collection
      # so a stale document cannot decide visibility.
      it 'returns the ids for ProjectsFinder to intersect, filter and sort' do
        allow(finder).to receive(:search).and_return([[project.id], 1])

        expect(finder.execute).to contain_exactly(project.id)
      end
    end

    describe 'reading the response' do
      let_it_be(:project) { create(:project) }

      it 'maps each hit to its project id' do
        allow(::Gitlab::Search::Client).to receive(:execute_search).and_yield(
          { 'hits' => { 'total' => { 'value' => 1 }, 'hits' => [{ '_source' => { 'id' => project.id } }] } }
        )

        expect(finder.execute).to contain_exactly(project.id)
      end

      it 'falls back rather than raising on an error response' do
        allow(::Gitlab::Search::Client).to receive(:execute_search).and_yield({ 'error' => { 'type' => 'timeout' } })

        expect(finder.execute).to be_nil
      end

      # ResponseMapper#failed? only reads `error`, so without this guard the partial hits
      # of a timed-out response would narrow the listing.
      it 'falls back rather than trusting the partial hits of a timed-out response' do
        allow(::Gitlab::Search::Client).to receive(:execute_search).and_yield(
          {
            'timed_out' => true,
            'hits' => { 'total' => { 'value' => 1 }, 'hits' => [{ '_source' => { 'id' => project.id } }] }
          }
        )

        expect(finder.execute).to be_nil
      end
    end
  end

  describe 'search options' do
    let(:params) do
      {
        search: 'test',
        visibility_level: Gitlab::VisibilityLevel::PUBLIC,
        language_name: 'Ruby'
      }
    end

    subject(:options) { finder.send(:search_options) }

    it 'maps every allowed filter onto an option the query builder reads', :aggregate_failures do
      expect(options[:visibility_levels]).to eq([Gitlab::VisibilityLevel::PUBLIC])
      expect(options[:repository_languages]).to eq('Ruby')
      expect(options[:search_level]).to eq(:global)
    end

    context 'without those params' do
      let(:params) { { search: 'test' } }

      it 'leaves them nil so the filters no-op', :aggregate_failures do
        expect(options[:visibility_levels]).to be_nil
        expect(options[:repository_languages]).to be_nil
      end
    end
  end

  describe 'search fields' do
    # fuzzy_search matches substrings; of the indexed fields only name_with_namespace is
    # ngram-analysed, so it has to be in both sets or `lab` would miss `gitlab-runner`.
    it 'always includes the ngram-analysed field' do
      expect(described_class::SEARCH_FIELDS).to include(a_string_starting_with('name_with_namespace'))
      expect(described_class::ROUTE_SEARCH_FIELDS).to include(a_string_starting_with('name_with_namespace'))
    end

    where(:extra_params, :fields) do
      [
        [{}, described_class::SEARCH_FIELDS],
        [{ search_namespaces: true }, described_class::ROUTE_SEARCH_FIELDS]
      ]
    end

    with_them do
      it 'searches the matching field set' do
        allow(::Gitlab::Search::Client).to receive(:execute_search).and_return(nil)

        expect(::Search::Elastic::ProjectQueryBuilder).to receive(:build)
          .with(hash_including(options: hash_including(fields: fields))).and_return({})

        described_class.new(user, params.merge(extra_params)).execute
      end
    end
  end

  # Asserting on use_elasticsearch_finder? and search_options is not enough: a filter the
  # query never applies is ignored by Elasticsearch, which then returns a wider set than
  # PostgreSQL without any error. Every entry in ALLOWED_ES_FILTERS needs a case here.
  describe 'parity with ProjectsFinder for every allowed filter', :elastic, :sidekiq_inline do
    let_it_be(:ruby) { create(:programming_language, name: 'Ruby') }
    let_it_be(:go) { create(:programming_language, name: 'Go') }

    let_it_be(:public_ruby) { create(:project, :public, name: 'test-public-ruby') }
    let_it_be(:public_go) { create(:project, :public, name: 'test-public-go') }
    let_it_be(:internal_ruby) { create(:project, :internal, name: 'test-internal-ruby') }
    let_it_be(:member_private) { create(:project, :private, name: 'test-member-private', developers: [user]) }
    let_it_be(:other_private) { create(:project, :private, name: 'test-other-private') }

    before_all do
      { ruby => [public_ruby, internal_ruby], go => [public_go, member_private] }.each do |language, projects|
        projects.each { |project| create(:repository_language, project: project, programming_language: language) }
      end
    end

    before do
      stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)
      ::Elastic::ProcessInitialBookkeepingService.track!(public_ruby, public_go, internal_ruby, member_private,
        other_private)
      ensure_elasticsearch_index!
    end

    # @note Ids, because the advanced finder returns ids for ProjectsFinder to intersect with
    #   its authorized collection rather than records.
    def postgresql_result_ids(user, params)
      stub_feature_flags(projects_advanced_finder: false)

      ::ProjectsFinder.new(params: params.dup, current_user: user).execute.map(&:id)
    end

    where(:case_name, :extra_params) do
      [
        [:search_only, {}],
        [:public, { visibility_level: Gitlab::VisibilityLevel::PUBLIC }],
        [:internal, { visibility_level: Gitlab::VisibilityLevel::INTERNAL }],
        # Combined with membership: only the private project the user belongs to.
        [:private, { visibility_level: Gitlab::VisibilityLevel::PRIVATE }],
        [:private_as_string, { visibility_level: Gitlab::VisibilityLevel::PRIVATE.to_s }],
        [:language, { language_name: 'Ruby' }],
        [:language_and_visibility, { language_name: 'Go', visibility_level: Gitlab::VisibilityLevel::PRIVATE }]
      ]
    end

    with_them do
      it 'returns the same projects as ProjectsFinder' do
        params = { search: 'test' }.merge(extra_params)
        # with_them names its context after case_name, which shadows described_class.
        finder = ::Search::AdvancedFinders::ProjectsFinder.new(user, params)

        expect(finder.use_elasticsearch_finder?).to be(true), "#{case_name} unexpectedly fell back"

        results = finder.execute
        expect(results).not_to be_nil, "#{case_name} matched nothing in Elasticsearch"
        expect(results).to match_array(postgresql_result_ids(user, params)), "#{case_name} diverged"
      end
    end

    # The index computes active in Ruby while PostgreSQL uses ancestor-aware scopes, so
    # cover each way a project can be inactive, on its own and through an ancestor group.
    context 'with active' do
      let_it_be(:active_group) { create(:group, :public) }
      let_it_be(:archived_group) { create(:group, :public, :archived) }
      let_it_be(:deletion_scheduled_group) { create(:group_with_deletion_schedule, :public) }
      let_it_be(:deletion_scheduled_subgroup) { create(:group, :public, parent: deletion_scheduled_group) }

      let_it_be(:in_active_group) { create(:project, :public, group: active_group, name: 'test-in-active-group') }
      let_it_be(:archived) { create(:project, :public, :archived, name: 'test-archived') }
      let_it_be(:aimed_for_deletion) { create(:project, :public, :aimed_for_deletion, name: 'test-aimed') }
      let_it_be(:under_archived) do
        create(:project, :public, group: archived_group, name: 'test-under-archived')
      end

      let_it_be(:under_deletion) do
        create(:project, :public, group: deletion_scheduled_subgroup, name: 'test-under-deletion')
      end

      let(:active_projects) { [public_ruby, public_go, internal_ruby, member_private, in_active_group] }
      let(:inactive_projects) { [archived, aimed_for_deletion, under_archived, under_deletion] }

      before do
        ::Elastic::ProcessInitialBookkeepingService.track!(in_active_group, *inactive_projects)
        ensure_elasticsearch_index!
      end

      where(:active) { [true, false] }

      with_them do
        it 'returns the same projects as ProjectsFinder', :aggregate_failures do
          params = { search: 'test', active: active }
          finder = ::Search::AdvancedFinders::ProjectsFinder.new(user, params)
          expected = (active ? active_projects : inactive_projects).map(&:id)

          expect(finder.use_elasticsearch_finder?).to be(true)
          expect(finder.execute).to match_array(expected)
          expect(postgresql_result_ids(user, params)).to match_array(expected)
        end
      end
    end

    # PostgreSQL matches language names case-insensitively; the index keyword is exact.
    # A miss returns no hits, and no hits fall back, so the backends still agree.
    it 'falls back when the language name differs only in case' do
      params = { search: 'test', language_name: 'ruby' }

      expect(described_class.new(user, params).execute).to be_nil
      expect(postgresql_result_ids(user, params)).to contain_exactly(public_ruby.id, internal_ruby.id)
    end
  end
end
