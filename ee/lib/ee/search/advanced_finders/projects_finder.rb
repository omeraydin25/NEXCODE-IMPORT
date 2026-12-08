# frozen_string_literal: true

# Elasticsearch filters, PostgreSQL sorts: the index stores name and path as analysed
# text and cannot sort on them. Sorting the re-hydrated relation is only sound for a
# complete match set, so a truncated or empty one falls back instead.
module EE
  module Search
    module AdvancedFinders
      module ProjectsFinder
        extend ActiveSupport::Concern
        extend ::Gitlab::Utils::Override
        include ::Gitlab::Utils::StrongMemoize

        # PostgreSQL re-applies every filter, so one Elasticsearch ignores only widens the hit set.
        # archived is left for https://gitlab.com/gitlab-org/gitlab/-/issues/640027; last_activity_*
        # is absent because activity bumps it with touch_all, which skips reindexing.
        ALLOWED_ES_FILTERS = %i[
          active
          language_name
          search
          visibility_level
        ].freeze

        # Read by this finder or applied by PostgreSQL after narrowing, so never a reason to decline.
        CONTROL_KEYS = %i[sort search_namespaces filter_expired_saml_session_projects].freeze

        # ProjectsFinder defaults these, so counting their no-op values as filters would
        # keep every request on PostgreSQL.
        NO_OP_WHEN_FALSY = %i[
          imported
          membership
          owned
          personal
          starred
          with_issues_enabled
          with_merge_requests_enabled
        ].freeze

        # Callers paginate the returned relation, so the match set is fetched up front.
        RESULT_LIMIT = 1_000

        ACTIVE_BACKFILL_MIGRATION = :backfill_active_on_projects

        SEARCH_FIELDS = %w[name_with_namespace^10 name^10 path^9 description].freeze
        ROUTE_SEARCH_FIELDS = %w[name^10 name_with_namespace^10 path^9 path_with_namespace description].freeze

        attr_reader :current_user, :params

        override :use_elasticsearch_finder?
        def use_elasticsearch_finder?
          advanced_search_available? &&
            searching? &&
            expressible_active? &&
            anonymous_search_allowed? &&
            allowed_filters?
        end

        # @return [Array<Integer>, nil] project ids, or nil to fall back to PostgreSQL
        def execute
          result = search
          return unless result

          ids, total_count = result

          return if total_count > RESULT_LIMIT

          # No hits can mean the project is not indexed yet rather than absent, so let
          # PostgreSQL answer instead of treating an empty match set as authoritative.
          return if ids.empty?

          ids
        end

        private

        def search
          query = ::Search::Elastic::ProjectQueryBuilder.build(
            query: params[:search],
            options: search_options
          )

          ::Gitlab::Search::Client.execute_search(query: query, options: search_options) do |raw|
            mapper = ::Search::Elastic::ResponseMapper.new(raw, search_options)
            next if mapper.failed?
            # A timed-out response carries partial hits, and ResponseMapper#failed? only
            # looks at `error`. Trusting them would silently drop projects, so treat a
            # timeout as no answer and let PostgreSQL serve the request.
            next if raw.respond_to?(:[]) && raw['timed_out']

            [mapper.results.map { |hit| hit.dig(:_source, :id) }, mapper.total_count]
          end
        rescue ::Gitlab::Search::Client::ConnectionError,
          ::Gitlab::Search::Client::AuthorizationError,
          ::Elastic::TimeoutError,
          ::Elasticsearch::Transport::Transport::Error,
          ::Faraday::Error => e
          ::Gitlab::ErrorTracking.track_exception(e, class: self.class.name)

          nil
        end

        def search_options
          {
            current_user: current_user,
            klass: ::Project,
            search_level: :global,
            # Narrows the index's default field set, which also matches the namespace.
            fields: search_fields,
            page: 1,
            per_page: RESULT_LIMIT,
            # Only the id is read out of each hit, and RESULT_LIMIT hits is a large payload.
            source_fields: [:id],
            # The indexed archived field is already ancestor-aware, but ProjectsFinder's
            # archived param is not in ALLOWED_ES_FILTERS yet, so leave by_archived off. Tracked in
            # https://gitlab.com/gitlab-org/gitlab/-/issues/640027.
            include_archived: true,
            active: params[:active],
            visibility_levels: visibility_levels,
            repository_languages: params[:language_name]
          }
        end
        strong_memoize_attr :search_options

        def visibility_levels
          levels = params[:visibility_level]
          return if levels.blank?

          Array(levels).map(&:to_i)
        end

        def search_fields
          params[:search_namespaces].present? ? ROUTE_SEARCH_FIELDS : SEARCH_FIELDS
        end

        def searching?
          params[:search].present?
        end

        # @note by_search skips the term entirely for anonymous users while this ops flag is on,
        #   so serving it from Elasticsearch would re-enable a disabled search.
        def anonymous_search_allowed?
          return true if current_user.present?

          ::Feature.disabled?(:disable_anonymous_project_search, type: :ops) # rubocop:disable Gitlab/FeatureFlagWithoutActor -- mirrors Projects::SearchFilter, which has no actor for anonymous users
        end

        # @note Documents written before the backfill carry no active field, so a term
        #   filter on it would drop them. Decline until every document has one.
        def expressible_active?
          params[:active].nil? ||
            ::Elastic::DataMigrationService.migration_has_finished?(ACTIVE_BACKFILL_MIGRATION)
        end

        def allowed_filters?
          (constraining_params - ALLOWED_ES_FILTERS).empty?
        end

        # @note params may be ActionController::Parameters, which is not Enumerable, so read
        #   each key rather than iterating pairs.
        def constraining_params
          params.keys.filter_map do |key|
            value = params[key]
            key = key.to_sym

            next if CONTROL_KEYS.include?(key)
            next if value.nil?
            next if NO_OP_WHEN_FALSY.include?(key) && !value

            key
          end
        end

        def advanced_search_available?
          ::Gitlab::CurrentSettings.elasticsearch_search? &&
            !::Gitlab::CurrentSettings.advanced_search_indexing_paused?
        end
      end
    end
  end
end
