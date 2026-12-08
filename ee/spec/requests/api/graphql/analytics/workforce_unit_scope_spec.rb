# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'analytics aggregation scoped by workforce units', :click_house, :saas, :aggregate_failures,
  time_travel_to: '2026-01-30', feature_category: :value_stream_management do
  include GraphqlHelpers
  include ClickHouseHelpers

  let_it_be(:organization) { create(:organization) }
  let_it_be(:group) { create(:group_with_plan, plan: :ultimate_plan, organization: organization) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:other_project) { create(:project, group: group) }
  let_it_be(:current_user) { create(:user, organization: organization, maintainer_of: group) }

  let_it_be(:hierarchy) { create(:workforce_hierarchy, group: group) }
  let_it_be(:root) { create(:workforce_unit, hierarchy: hierarchy) }
  let_it_be(:child) { create(:workforce_unit, parent: root) }
  let_it_be(:root_user) { member_of(root) }
  let_it_be(:child_user) { member_of(child) }
  let_it_be(:outsider) { create(:user) }

  let(:unit_ids) { [root.to_global_id.to_s] }
  let(:scope_arguments) do
    %(descendantsScope: { workforceUnitIds: #{unit_ids.to_json}, projectFullPaths: ["#{project.full_path}"] })
  end

  let(:query) do
    <<~GQL
      query {
        group(fullPath: "#{group.full_path}") {
          analytics { mergeRequests(#{scope_arguments}) { aggregated { nodes { totalCount } } } }
        }
      }
    GQL
  end

  let(:total_count) { graphql_data.dig('group', 'analytics', 'mergeRequests', 'aggregated', 'nodes', 0, 'totalCount') }

  def member_of(unit)
    person = create(:workforce_person, :matched, hierarchy: unit.hierarchy)
    create(:workforce_unit_membership, unit: unit, person: person)
    person.user
  end

  def capture_scope_sql
    sql = nil
    allow(Analytics::AggregationEngines::MergeRequests).to receive(:prepare_base_aggregation_scope)
      .and_wrap_original do |original, *args, **kwargs|
        original.call(*args, **kwargs).tap { |builder| sql = builder.to_sql }
      end

    yield

    sql
  end

  before do
    now = Time.current

    insert_merge_requests_to_click_house([
      { id: 1, author_id: root_user.id, created_at: now, project: project },
      { id: 2, author_id: child_user.id, created_at: now, project: project },
      { id: 3, author_id: child_user.id, created_at: now, project: other_project },
      { id: 4, author_id: outsider.id, created_at: now, project: project }
    ])
    stub_current_organization(organization)
    stub_feature_flags(workforce_unit_filter: true, aggregation_engine_request_limits: false)
    stub_licensed_features(cycle_analytics_for_groups: true, workforce_hierarchies: true)
    stub_saas_features(workforce_hierarchies: true)
    allow(Gitlab::ClickHouse).to receive_messages(globally_enabled_for_analytics?: true, siphon_enabled?: true)
  end

  it 'filters the prepared scope by the matched users of the unit subtree next to the source path' do
    sql = capture_scope_sql { post_graphql(query, current_user: current_user) }

    expect(graphql_errors).to be_nil
    expect(sql).to include("startsWith(`merge_requests`.`traversal_path`, " \
      "'#{project.project_namespace.traversal_path(with_organization: true)}')")
    expect(sql).to match(/`author_id` IN \((#{root_user.id}, #{child_user.id}|#{child_user.id}, #{root_user.id})\)/)
    author_ids = sql[/`author_id` IN \(([\d, ]+)\)/, 1].split(',').map(&:to_i)
    expect(author_ids).to contain_exactly(root_user.id, child_user.id)
  end

  it 'aggregates only the rows of the unit members within the requested sources' do
    post_graphql(query, current_user: current_user)

    expect(total_count).to eq(2)
  end

  context 'with a merge request deleted in Siphon' do
    before do
      now = Time.current

      insert_merge_requests_to_click_house([
        { id: 5, author_id: child_user.id, created_at: now, project: project, _siphon_replicated_at: now - 2.hours }
      ])
      # A separate insert, like Siphon: rows of one insert are merged by ClickHouse before they are stored.
      insert_merge_requests_to_click_house([
        { id: 5, author_id: nil, created_at: now, project: project, _siphon_replicated_at: now - 1.hour,
          _siphon_deleted: true }
      ])
    end

    it 'does not count the deleted merge request' do
      post_graphql(query, current_user: current_user)

      expect(total_count).to eq(2)
    end
  end

  context 'with a child unit' do
    let(:unit_ids) { [child.to_global_id.to_s] }

    it 'excludes the members of the parent unit' do
      post_graphql(query, current_user: current_user)

      expect(total_count).to eq(1)
    end
  end

  context 'with more units than the argument accepts' do
    let(:unit_ids) do
      Array.new(Types::BaseArgument::MAX_ARRAY_SIZE + 1) do |i|
        Gitlab::GlobalId.build(model_name: 'Workforce::Unit', id: i + 1).to_s
      end
    end

    let(:query) do
      <<~GQL
        query($unitIds: [WorkforceUnitID!]) {
          group(fullPath: "#{group.full_path}") {
            analytics {
              mergeRequests(descendantsScope: { workforceUnitIds: $unitIds }) { aggregated { nodes { totalCount } } }
            }
          }
        }
      GQL
    end

    it 'rejects the request before resolving the units' do
      expect(Workforce::ResolveUnitUsersService).not_to receive(:new)

      post_graphql(query, current_user: current_user, variables: { unitIds: unit_ids })

      expect(graphql_errors).to include(a_hash_including(
        'message' => "workforceUnitIds is too long (maximum is #{Types::BaseArgument::MAX_ARRAY_SIZE})"
      ))
    end
  end

  context 'with an empty list' do
    let(:unit_ids) { [] }

    it 'selects no rows instead of lifting the filter' do
      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(total_count).to eq(0)
    end
  end

  context 'without workforce units' do
    let(:scope_arguments) { %(descendantsScope: { projectFullPaths: ["#{project.full_path}"] }) }

    let(:units_arguments) do
      %(descendantsScope: { workforceUnitIds: #{unit_ids.to_json}, projectFullPaths: ["#{project.full_path}"] })
    end

    def query_for(arguments)
      <<~GQL
        query {
          group(fullPath: "#{group.full_path}") {
            analytics { mergeRequests(#{arguments}) { aggregated { nodes { totalCount } } } }
          }
        }
      GQL
    end

    def record_queries(arguments)
      click_house_count = 0
      allow(ClickHouse::Client).to receive(:select).and_wrap_original do |original, *args, **kwargs|
        click_house_count += 1
        original.call(*args, **kwargs)
      end

      postgres = ActiveRecord::QueryRecorder.new do
        post_graphql(query_for(arguments), current_user: current_user)
      end

      { postgres: postgres.log, click_house: click_house_count }
    end

    it 'builds the scope without a user condition' do
      sql = capture_scope_sql { post_graphql(query, current_user: current_user) }

      expect(graphql_errors).to be_nil
      expect(total_count).to eq(3)
      expect(sql).not_to include('author_id')
    end

    it 'never resolves workforce units and runs no workforce Postgres queries or extra ClickHouse queries' do
      post_graphql(query_for(units_arguments), current_user: current_user) # warm up caches

      with_units = record_queries(units_arguments)
      allow(Workforce::ResolveUnitUsersService).to receive(:new).and_raise('workforce units must not be resolved')
      first = record_queries(scope_arguments)
      second = record_queries(scope_arguments)

      expect(graphql_errors).to be_nil
      expect(with_units[:postgres].grep(/workforce_/)).not_to be_empty
      expect(first[:postgres].grep(/workforce_/)).to be_empty
      expect(first[:postgres].size).to eq(second[:postgres].size)
      expect(first[:click_house]).to eq(with_units[:click_house])
    end
  end

  context 'when the unit is of another organization' do
    before do
      stub_current_organization(create(:organization))
    end

    it 'reports the unit as not accessible' do
      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to include(hash_including('message' => /workforce units are not accessible/))
    end
  end

  context 'with a granular token' do
    let(:permissions) { %w[read_workforce_hierarchy read_cycle_analytics] }
    let(:pat) { create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(group), permissions: permissions) }

    def post_with_token
      post_graphql(query, token: { personal_access_token: pat })
    end

    it 'filters by the units when the token holds the workforce permission' do
      post_with_token

      expect(graphql_errors).to be_nil
      expect(total_count).to eq(2)
    end

    context 'without the workforce permission' do
      let(:permissions) { %w[read_cycle_analytics] }

      it 'reports the unit as not accessible' do
        post_with_token

        expect(graphql_errors).to include(hash_including('message' => /workforce units are not accessible/))
      end

      it 'records the denied permission' do
        allow(::Current).to receive(:add_granular_denied_permissions).and_call_original

        post_with_token

        expect(::Current).to have_received(:add_granular_denied_permissions)
          .with(array_including(:read_workforce_hierarchy))
      end
    end
  end

  context 'with a legacy token' do
    let(:pat) { create(:personal_access_token, user: current_user, scopes: %w[api]) }

    it 'filters by the units' do
      post_graphql(query, token: { personal_access_token: pat })

      expect(total_count).to eq(2)
    end
  end
end
