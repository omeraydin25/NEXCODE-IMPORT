# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'graphql queries', feature_category: :api do
  include GraphqlQueryComplexityHelper

  complexity_overrides = {
    # Project management: https://gitlab.com/gitlab-org/gitlab/-/issues/584292
    'app/assets/javascripts/boards/graphql/lists_issues.query.graphql' => 540,
    # Selecting duoCreatedSession in the shared note fragment raised this by 5.
    # The EE fragment also gained duoCreatedSession { id }, raising it by a further 21.
    # See https://gitlab.com/gitlab-org/gitlab/-/merge_requests/250722
    # See https://gitlab.com/gitlab-org/gitlab/-/merge_requests/250297
    # The EE fragment's agentPresence selection raised it by a further 66.
    # See https://gitlab.com/gitlab-org/gitlab/-/merge_requests/262222
    'app/assets/javascripts/work_items/graphql/notes/work_item_notes_by_iid.query.graphql' => 556,
    'ee/app/assets/javascripts/boards/graphql/lists_epics_with_color.query.graphql' => 340,
    'ee/app/assets/javascripts/iterations/queries/iteration_issues_with_label_filter.query.graphql' => 310,

    # @persist on workItems made ClientFieldRedactor drop the whole query; it was previously skipped here.
    # The override first scored it: https://gitlab.com/gitlab-org/gitlab/-/merge_requests/250181.
    # Issue.startDate adds 2 to that static score; runtime budgets are checked below.
    'ee/app/assets/javascripts/issues/dashboard/queries/get_issues.query.graphql' => 269,

    # The `pipelineLinks` and `workflowLinks` connections raised this query's static score
    # to 320, past the default 250 cap.
    # See https://gitlab.com/gitlab-org/gitlab/-/merge_requests/256753
    # and https://gitlab.com/gitlab-org/gitlab/-/merge_requests/267648
    'ee/app/assets/javascripts/ai/duo_agents_platform/graphql/queries/' \
      'get_agent_flow_linked_items.query.graphql' => 321,

    # Code review: https://gitlab.com/gitlab-org/gitlab/-/issues/584293
    'app/assets/javascripts/ci/merge_requests/graphql/queries/get_merge_request_pipelines.query.graphql' => 718,
    'app/assets/javascripts/analytics/merge_request_analytics/graphql/queries/throughput_table.query.graphql' => 320,

    'app/assets/javascripts/merge_requests/list/queries/group/get_merge_requests.query.graphql' => 251,
    'ee/app/assets/javascripts/merge_requests/list/queries/group/get_merge_requests.query.graphql' => 251,

    # The analyzer scores every @include facet at once. GetMergeRequestTool rejects detail=full_patch with other
    # facets, so a real call stays under the limit.
    # Suggestions on the notes and discussions facets, plus the reviewers and labels in the base response, raise
    # the score to 479. The analyzer ignores `first:`, so it prices suggestions at the default page size of 100
    # instead of 20.
    # MCP server: https://gitlab.com/gitlab-org/gitlab/-/issues/605878
    # The diffsOverflow field under $includeDiffs now measures 480.
    'app/graphql/queries/mcp/merge_requests/get_merge_request.query.graphql' => 485,

    # The analyzer scores every @include facet at once. GetWorkItemTool rejects notes with discussions, so a real
    # call stays under the limit. See https://gitlab.com/groups/gitlab-org/-/work_items/20609
    'app/graphql/queries/mcp/work_items/get_work_item.query.graphql' => 339,

    # Package registry: https://gitlab.com/gitlab-org/gitlab/-/issues/584294
    'app/assets/javascripts/packages_and_registries/package_registry/graphql/queries/get_packages.query.graphql' => 277,

    # Adding `duoSastVrWorkflowEnabled` to the shared `VulnerabilityBaseFields`
    # fragment raised each of these limits by 10.
    # See: https://gitlab.com/gitlab-org/gitlab/-/merge_requests/235353
    'ee/app/assets/javascripts/vulnerability_report/graphql/queries/group_vulnerabilities.query.graphql' => 320,
    'ee/app/assets/javascripts/vulnerability_report/graphql/queries/instance_vulnerabilities.query.graphql' => 310,
    'ee/app/assets/javascripts/vulnerability_report/graphql/queries/project_vulnerabilities.query.graphql' => 355,

    # Security Policies: PolicyScopeList fans out per-category attribute connections
    # (BusinessImpact, Application, BusinessUnit, Exposure for both including/excluding),
    # each selecting `count` so the UI can render a "+ N more" total while loading only
    # the first few nodes. Will collapse to a single field once
    # https://gitlab.com/gitlab-org/gitlab/-/issues/596686 ships.
    'ee/app/assets/javascripts/security_orchestration/graphql/queries/' \
      'group_security_policies.query.graphql' => 320,
    'ee/app/assets/javascripts/security_orchestration/graphql/queries/' \
      'project_security_policies.query.graphql' => 320,

    # Organizations: https://gitlab.com/gitlab-org/gitlab/-/issues/584299
    # This is a false-positive as the two large fields (contributedProjects and starredProjects) are
    # activated conditionally. This has a much lower complexity score in practice.
    'app/assets/javascripts/projects/your_work/graphql/queries/user_projects.query.graphql' => 263,

    # Pipeline execution: https://gitlab.com/gitlab-org/gitlab/-/issues/584301
    'app/assets/javascripts/ci/pipelines_page/graphql/queries/get_pipelines.query.graphql' => 333,
    'app/assets/javascripts/ci/commit/graphql/queries/get_commit_pipelines.query.graphql' => 301,
    'app/assets/javascripts/ci/merge_requests/graphql/queries/get_new_merge_request_pipelines.query.graphql' => 290,

    # Merge request AI overview: this check ignores `first` and prices the resolver as if
    # `sort` and `search` were set. With 50 threads a page it scores about 182 of 300 at runtime.
    'ee/app/assets/javascripts/merge_requests/ai_overview/queries/' \
      'mr_ai_overview_discussions.query.graphql' => 323,

    # Workforce unit filter: this check ignores `first` and prices `units` at its 1,000 `max_page_size`.
    # The query asks for `first: 1000`, which scores below the limit at runtime (see the example below).
    'ee/app/assets/javascripts/explore/analytics_dashboards/graphql/' \
      'workforce_hierarchies.query.graphql' => 360
  }

  describe 'complexity' do
    Graphql::QueryDocumentGroups.by_feature_directory.each do |directory, definitions|
      describe directory do
        it 'has no query that exceeds its complexity limit', :aggregate_failures do
          Graphql::QueryDocumentGroups.each_query(definitions) do |relative_path, definition|
            limit = complexity_overrides.fetch(relative_path, GitlabSchema::AUTHENTICATED_MAX_COMPLEXITY)
            complexity = definition.complexity(GitlabSchema)

            expect(complexity).to be < limit, "expected #{relative_path} to have complexity below #{limit}, " \
              "got #{complexity}"
          end
        end
      end
    end
  end

  describe 'workforce hierarchies query runtime complexity' do
    let(:definition) do
      Gitlab::Graphql::Queries.find(
        Rails.root.join('ee/app/assets/javascripts/explore/analytics_dashboards/graphql/' \
          'workforce_hierarchies.query.graphql')
      ).first
    end

    it 'stays within the authenticated complexity limit at the requested page size' do
      complexity = query_complexity_with_typename(definition.text, {})

      expect(complexity).to be < GitlabSchema::AUTHENTICATED_MAX_COMPLEXITY
    end
  end

  describe 'dashboard issue query runtime complexity' do
    let(:definition) do
      Gitlab::Graphql::Queries.find(
        Rails.root.join('ee/app/assets/javascripts/issues/dashboard/queries/get_issues.query.graphql')
      ).first
    end

    it 'stays within the authenticated complexity limit at the maximum page size with search and sort' do
      complexity = query_complexity_with_typename(definition.text, {
        "isSignedIn" => true,
        "hideUsers" => false,
        "firstPageSize" => 100,
        "sort" => "CREATED_DESC",
        "search" => "issue"
      })

      expect(complexity).to be <= GitlabSchema::AUTHENTICATED_MAX_COMPLEXITY
    end
  end

  # Unauthenticated users load the work items list too, so the full list query must stay within the
  # unauthenticated limit i.e. <= DEFAULT_MAX_COMPLEXITY (200), at every page size the list offers.
  # The query only selects the fields the slim list query does not, so the two together stay under
  # the cap without dropping data.
  describe 'work items list query complexity' do
    # Every page size the list offers, mirroring `PAGE_SIZES` in
    # `app/assets/javascripts/vue_shared/components/page_size_selector.vue`.
    list_page_sizes = [20, 50, 100].freeze

    %w[
      app/assets/javascripts/work_items/list/graphql/get_work_items_full.query.graphql
      ee/app/assets/javascripts/work_items/list/graphql/get_work_items_full.query.graphql
    ].each do |query_path|
      describe query_path do
        let(:definition) { Gitlab::Graphql::Queries.find(Rails.root.join(query_path)).first }

        list_page_sizes.each do |page_size|
          it "does not exceed unauthenticated max complexity at page size #{page_size}" do
            complexity = query_complexity_with_typename(definition.text, {
              "firstPageSize" => page_size
            })

            expect(complexity).to be <= GitlabSchema::DEFAULT_MAX_COMPLEXITY
          end
        end
      end
    end
  end

  # The work item detail queries must stay within the cap for both authenticated regular users and
  # admins. This guards against regressions where adding fields to the WorkItemFeatures fragment
  # pushes complexity past the cap.
  #
  # Note: the detail query sits exactly at the unauthenticated cap (DEFAULT_MAX_COMPLEXITY), so a
  # new field pushes it over. Making room needs the remaining expensive features split into their
  # own queries, which is tracked in https://gitlab.com/gitlab-org/gitlab/-/issues/587972
  describe 'work item detail/mutation query complexity' do
    # `query_complexity_with_typename` injects `__typename` (as Apollo Client does at
    # runtime) so these guards reflect the real complexity the server evaluates. The raw
    # query text under-counts and hid real breaches (the detail query measured 240 here
    # but was 255 in production). We assert `<=` the limit since the server only rejects
    # queries that *exceed* it.
    #
    # Every document that returns a full work item payload is listed, since they all pull
    # in the same widgets/features fragments and therefore all sit close to the limit.
    %w[
      app/assets/javascripts/work_items/graphql/work_item_by_iid.query.graphql
      app/assets/javascripts/work_items/graphql/work_item_by_id.query.graphql
      app/assets/javascripts/work_items/graphql/create_work_item.mutation.graphql
      app/assets/javascripts/work_items/graphql/update_work_item.mutation.graphql
      app/assets/javascripts/work_items/graphql/work_item_convert.mutation.graphql
      app/assets/javascripts/work_items/graphql/move_work_item.mutation.graphql
      app/assets/javascripts/work_items/graphql/add_linked_items.mutation.graphql
      app/assets/javascripts/work_items/graphql/work_item_updated.subscription.graphql
    ].each do |query_path|
      describe query_path do
        let(:definition) { Gitlab::Graphql::Queries.find(Rails.root.join(query_path)).first }

        it 'does not exceed authenticated max complexity' do
          complexity = query_complexity_with_typename(definition.text, {})

          expect(complexity).to be <= GitlabSchema::AUTHENTICATED_MAX_COMPLEXITY
        end

        it 'does not exceed admin max complexity' do
          complexity = query_complexity_with_typename(definition.text, {})

          expect(complexity).to be <= GitlabSchema::ADMIN_MAX_COMPLEXITY
        end
      end
    end
  end

  # Anonymous visitors load the work item detail queries, so those are bound by the
  # unauthenticated limit too, not just the authenticated one asserted above. Mutations and
  # subscriptions need a session, so they are deliberately not listed here.
  # See https://gitlab.com/gitlab-org/gitlab/-/issues/587972
  describe 'work item detail query complexity for unauthenticated users' do
    %w[
      app/assets/javascripts/work_items/graphql/work_item_by_iid.query.graphql
      app/assets/javascripts/work_items/graphql/work_item_by_id.query.graphql
    ].each do |query_path|
      describe query_path do
        let(:definition) { Gitlab::Graphql::Queries.find(Rails.root.join(query_path)).first }

        it 'does not exceed unauthenticated max complexity' do
          complexity = query_complexity_with_typename(definition.text, {})

          expect(complexity).to be <= GitlabSchema::DEFAULT_MAX_COMPLEXITY
        end
      end
    end
  end

  complexity_overrides.each_key do |file|
    describe "complexity override for #{file}" do
      it 'references an existing file' do
        # Remove the file from the override list to pass this test.
        expect(File.exist?(Rails.root.join(file))).to be(true)
      end
    end
  end
end
