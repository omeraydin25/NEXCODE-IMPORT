# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.workforceHierarchies', :saas, feature_category: :value_stream_management do
  include GraphqlHelpers

  # The default organization, which granular tokens of the users below also belong to.
  let_it_be(:organization) { create(:common_organization) }
  let_it_be(:tenant) { create(:group, organization: organization) }
  let_it_be(:hierarchy) { create(:workforce_hierarchy, group: tenant) }
  let_it_be(:root) { create(:workforce_unit, hierarchy: hierarchy) }
  let_it_be(:child) { create(:workforce_unit, parent: root) }
  let_it_be(:grandchild) { create(:workforce_unit, parent: child) }
  let_it_be(:other_type) { create(:workforce_unit, hierarchy: hierarchy, unit_type: 'cost_center') }
  let_it_be(:maintainer) { create(:user) }
  let_it_be(:developer) { create(:user) }

  let(:query) do
    <<~GQL
      query {
        workforceHierarchies {
          nodes {
          id
          group { fullPath }
          units(type: "supervisory") { nodes { id name type parentId } }
          }
        }
      }
    GQL
  end

  let(:hierarchies) { graphql_data_at(:workforce_hierarchies, :nodes) }

  before_all do
    tenant.add_maintainer(maintainer)
    tenant.add_developer(developer)
  end

  before do
    stub_current_organization(organization)
    stub_licensed_features(workforce_hierarchies: true)
    stub_saas_features(workforce_hierarchies: true)
    stub_feature_flags(workforce_unit_filter: true)
  end

  it 'returns the units of the hierarchy with parent ids derived from the path' do
    post_graphql(query, current_user: maintainer)

    units = hierarchies.first['units']['nodes']
    expect(units.pluck('id')).to eq([root, child, grandchild].map { |unit| unit.to_global_id.to_s })
    expect(units.pluck('parentId')).to eq([nil, root, child].map { |unit| unit&.to_global_id&.to_s })
    expect(units.pluck('type').uniq).to eq(['supervisory'])
  end

  it 'pages aliased units fields independently' do
    aliased_query = graphql_query_for(:workforce_hierarchies, {},
      'nodes { first: units(type: "supervisory", first: 1) { nodes { id } } ' \
        'all: units(type: "supervisory") { nodes { id } } }')

    post_graphql(aliased_query, current_user: maintainer)

    expect(hierarchies.first['first']['nodes'].pluck('id')).to eq([root.to_global_id.to_s])
    expect(hierarchies.first['all']['nodes'].size).to eq(3)
  end

  it 'returns no hierarchies for a Developer' do
    post_graphql(query, current_user: developer)

    expect(hierarchies).to be_empty
  end

  it 'returns no hierarchies with the flag disabled' do
    stub_feature_flags(workforce_unit_filter: false)

    post_graphql(query, current_user: maintainer)

    expect(hierarchies).to be_empty
  end

  it 'returns no hierarchies for another organization' do
    stub_current_organization(create(:organization))

    post_graphql(query, current_user: maintainer)

    expect(hierarchies).to be_empty
  end

  it 'exposes no members, external identifiers or managers' do
    expect(Types::Workforce::UnitType.fields.keys).to contain_exactly('id', 'name', 'type', 'parentId')
    expect(Types::Workforce::HierarchyType.fields.keys).to contain_exactly('id', 'group', 'units')
  end

  describe 'sorting and pagination' do
    let_it_be(:current_user) { maintainer }
    let_it_be(:page_units, freeze: false) { create_list(:workforce_unit, 3, hierarchy: hierarchy) }

    let(:data_path) { [:workforce_hierarchies, :nodes, 0, :units] }

    def pagination_query(arguments)
      graphql_query_for(:workforce_hierarchies, {},
        "nodes { units(#{arguments.merge(type: 'supervisory')}) { " \
          "nodes { id } pageInfo { startCursor endCursor } } }")
    end

    it_behaves_like 'sorted paginated query', is_reversible: true do
      include_context 'no sort argument'

      let(:first_param) { 2 }
      let(:all_records) { [root, child, grandchild, *page_units].sort_by(&:id).map { |unit| unit.to_global_id.to_s } }
    end
  end

  describe 'granular PAT authorization' do
    it_behaves_like 'authorizing granular token permissions for GraphQL', :read_workforce_hierarchy do
      let(:user) { maintainer }
      let(:boundary_object) { tenant }
      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      :read_workforce_hierarchy do
      let(:user) { maintainer }
      let(:boundary_object) { tenant }
      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
      let(:skipped_data_path) { [:workforce_hierarchies, :nodes, 0, :units, :nodes] }
    end
  end

  it 'does not add queries per hierarchy' do
    reader = create(:user)
    tenant.add_maintainer(reader)
    create_list(:workforce_unit, 2, hierarchy: hierarchy)
    second_group = create(:group, organization: organization, maintainers: reader)
    create_list(:workforce_unit, 2, hierarchy: create(:workforce_hierarchy, group: second_group))
    post_graphql(query, current_user: reader)
    control = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: reader) }

    2.times do
      group = create(:group, organization: organization, maintainers: reader)
      create_list(:workforce_unit, 2, hierarchy: create(:workforce_hierarchy, group: group))
    end

    expect { post_graphql(query, current_user: reader) }.not_to exceed_query_limit(control)
    expect(hierarchies.size).to eq(4)
  end
end
