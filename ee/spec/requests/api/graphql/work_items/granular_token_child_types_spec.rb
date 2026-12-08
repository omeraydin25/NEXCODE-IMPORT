# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Work item child types read with a granular token', feature_category: :team_planning do
  include GraphqlHelpers

  let_it_be(:group) { create(:group, :private) }
  let_it_be(:project) { create(:project, :private, group: group) }
  let_it_be(:user) { create(:user, maintainer_of: group) }

  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

  describe 'timebox reports' do
    let_it_be(:issue) { create(:issue, project: project) }

    before do
      stub_licensed_features(milestone_charts: true, iterations: true)
    end

    context 'when querying the report of a milestone' do
      let_it_be(:milestone) do
        create(:milestone, project: project, start_date: '2020-01-01', due_date: '2020-01-15')
      end

      let(:boundary_object) { project }
      let(:query) do
        graphql_query_for(:milestone, { id: global_id_of(milestone) },
          'report { burnupTimeSeries { date } stats { total { count } complete { count } incomplete { count } } }')
      end

      before_all do
        create(:resource_milestone_event, issue: issue, milestone: milestone, action: :add, created_at: '2020-01-05')
      end

      [
        %i[milestone report burnup_time_series], %i[milestone report stats total],
        %i[milestone report stats complete], %i[milestone report stats incomplete]
      ].each do |path|
        it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
          :read_milestone do
          let(:skipped_data_path) { path }
        end
      end
    end

    context 'when the report of a milestone has an error' do
      let_it_be(:milestone) { create(:milestone, project: project) }

      let(:boundary_object) { project }
      let(:query) { graphql_query_for(:milestone, { id: global_id_of(milestone) }, 'report { error { code } }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        :read_milestone do
        let(:skipped_data_path) { %i[milestone report error] }
      end
    end

    context 'when querying the report of an iteration' do
      let_it_be(:iteration) { create(:iteration, iterations_cadence: create(:iterations_cadence, group: group)) }

      let(:boundary_object) { group }
      let(:query) do
        graphql_query_for(:iteration, { id: global_id_of(iteration) }, 'report { stats { total { count } } }')
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_iteration, :read_milestone] do
        let(:skipped_data_path) { %i[iteration report stats total] }
      end
    end
  end

  describe 'lifecycles' do
    let(:boundary_object) { group }
    let(:query) { graphql_query_for(:namespace, { full_path: group.full_path }, fields) }

    before do
      stub_licensed_features(work_item_status: true)
    end

    context 'when querying the lifecycles of a namespace' do
      let(:fields) { 'lifecycles { nodes { name statusCounts { count } } }' }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_namespace, :read_work_item] do
        let(:skipped_data_path) { %i[namespace lifecycles nodes name] }
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_namespace, :read_work_item] do
        let(:skipped_data_path) { %i[namespace lifecycles nodes status_counts] }
      end

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_namespace do
        let(:parent_data_path) { %i[namespace] }
        let(:field_data_path) { %i[namespace lifecycles] }
      end
    end

    context 'when querying the lifecycle templates of a namespace' do
      let(:fields) { 'lifecycleTemplates { name }' }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_namespace, :read_work_item] do
        let(:skipped_data_path) { %i[namespace lifecycle_templates] }
      end
    end
  end

  describe 'work item settings' do
    let(:fields) { 'workItemSettings { customizableTypeVisibility }' }

    before do
      stub_licensed_features(configurable_work_item_types: true)
      stub_saas_features(namespace_scoped_work_item_types: true)
    end

    context 'when querying through the group' do
      let(:boundary_object) { group }
      let(:query) { graphql_query_for(:group, { full_path: group.full_path }, fields) }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_group, :read_work_item] do
        let(:skipped_data_path) { %i[group work_item_settings] }
      end

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_group do
        let(:parent_data_path) { %i[group] }
        let(:field_data_path) { %i[group work_item_settings] }
      end
    end

    context 'when querying through the namespace' do
      let(:boundary_object) { group }
      let(:query) { graphql_query_for(:namespace, { full_path: group.full_path }, fields) }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_namespace, :read_work_item] do
        let(:skipped_data_path) { %i[namespace work_item_settings] }
      end
    end
  end

  describe 'Epic.userPermissions' do
    let_it_be(:epic) { create(:epic, group: group) }

    let(:boundary_object) { group }
    let(:query) do
      graphql_query_for(:group, { full_path: group.full_path },
        "epic(iid: \"#{epic.iid}\") { userPermissions { readEpic } }")
    end

    before do
      stub_licensed_features(epics: true)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_group, :read_epic] do
      let(:skipped_data_path) { %i[group epic user_permissions read_epic] }
    end
  end

  describe 'rolled up health status of a work item' do
    let_it_be(:work_item) { create(:work_item, :issue, project: project) }
    let_it_be(:child) { create(:work_item, :task, project: project, health_status: :on_track) }

    let(:boundary_object) { project }
    let(:query) do
      graphql_query_for(:work_item, { id: global_id_of(work_item) },
        'features { healthStatus { rolledUpHealthStatus { count } } }')
    end

    before_all do
      create(:parent_link, work_item_parent: work_item, work_item: child)
    end

    before do
      stub_licensed_features(issuable_health_status: true)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      :read_work_item do
      let(:skipped_data_path) { %i[work_item features health_status rolled_up_health_status count] }
    end
  end

  describe 'Query.workItemTypeIconDefinitions' do
    let(:boundary_object) { :user }
    let(:query) { graphql_query_for(:work_item_type_icon_definitions, {}, 'name') }

    before do
      stub_licensed_features(configurable_work_item_types: true)
    end

    context 'when a granular token authorizes the read of work item types' do
      let(:pat) do
        create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object),
          permissions: [::Authz::PermissionGroups::Assignable.preferred_for_permission(:read_work_item_type).name])
      end

      it 'returns the icon definitions', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:work_item_type_icon_definitions, :name)).to be_present
      end
    end

    context 'when a granular token does not authorize the read of work item types' do
      let(:pat) { create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object)) }

      it 'returns no icon definitions' do
        request

        expect(json_response['data']).to be_nil
      end
    end
  end
end
