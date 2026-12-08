# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying workforceSyncDefects on a group', feature_category: :value_stream_management do
  include GraphqlHelpers

  let_it_be(:owner) { create(:user) }
  let_it_be(:hierarchy) { create(:workforce_hierarchy) }
  let_it_be(:group) { hierarchy.group.tap { |group| group.add_owner(owner) } }
  let_it_be(:person_defect) do
    create(:workforce_sync_defect, hierarchy: hierarchy, subject_kind: :person, reason: :duplicate_email,
      external_xid: '100005', row_number: 7)
  end

  let_it_be(:membership_defect) do
    create(:workforce_sync_defect, hierarchy: hierarchy, subject_kind: :membership, reason: :unit_not_found,
      external_xid: '1001', related_xid: 'SUP_ORG_9')
  end

  let_it_be(:other_tenant_defect) { create(:workforce_sync_defect) }

  let(:current_user) { owner }
  let(:arguments) { {} }
  let(:fields) { 'nodes { id subjectKind reason externalXid relatedXid rowNumber createdAt }' }
  let(:query) do
    graphql_query_for(
      :group, { fullPath: group.full_path }, query_graphql_field(:workforceSyncDefects, arguments, fields)
    )
  end

  subject(:defects) do
    post_graphql(query, current_user: current_user)

    graphql_data_at(:group, :workforce_sync_defects, :nodes)
  end

  before do
    stub_saas_features(workforce_hierarchies: true)
    stub_licensed_features(workforce_hierarchies: true)
  end

  it 'returns the defects of the group, ordered by id' do
    expect(defects).to match([
      a_graphql_entity_for(person_defect, subject_kind: 'PERSON', reason: 'DUPLICATE_EMAIL',
        external_xid: '100005', related_xid: nil, row_number: 7),
      a_graphql_entity_for(membership_defect, subject_kind: 'MEMBERSHIP', reason: 'UNIT_NOT_FOUND',
        external_xid: '1001', related_xid: 'SUP_ORG_9', row_number: nil)
    ])
  end

  it 'does not run more queries when there are more defects' do
    post_graphql(query, current_user: current_user)

    control = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: current_user) }

    create_list(:workforce_sync_defect, 3, hierarchy: hierarchy)

    expect { post_graphql(query, current_user: current_user) }.not_to exceed_query_limit(control)
  end

  context 'with a fine-grained token' do
    let(:pat) do
      assignables = %i[read_group read_workforce_sync_defect].map do |permission|
        ::Authz::PermissionGroups::Assignable.for_permission(permission).min_by(&:name).name
      end.uniq

      create(:granular_pat, user: owner, boundary: ::Authz::Boundary.for(group), permissions: assignables)
    end

    it 'does not run more queries when there are more defects' do
      post_graphql(query, token: { personal_access_token: pat })

      control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
        post_graphql(query, token: { personal_access_token: pat })
      end

      create_list(:workforce_sync_defect, 3, hierarchy: hierarchy)

      expect { post_graphql(query, token: { personal_access_token: pat }) }.not_to exceed_all_query_limit(control)
      expect(graphql_data_at(:group, :workforce_sync_defects, :nodes).size).to eq(5)
    end
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', %i[read_group read_workforce_sync_defect] do
    let(:user) { owner }
    let(:boundary_object) { group }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
  end

  context 'with a subject kind' do
    let(:arguments) { { subjectKind: :MEMBERSHIP } }

    it 'returns only the defects about that kind of record' do
      expect(defects).to match([a_graphql_entity_for(membership_defect)])
    end
  end

  context 'when paginating' do
    let(:arguments) { { first: 1 } }
    let(:fields) { 'nodes { id } pageInfo { hasNextPage endCursor }' }

    it 'returns one page and a cursor to the next' do
      expect(defects).to match([a_graphql_entity_for(person_defect)])
      expect(graphql_data_at(:group, :workforce_sync_defects, :page_info)).to include('hasNextPage' => true)
    end
  end

  context 'when the user cannot administer the integrations of the group' do
    let_it_be(:maintainer) { create(:user, maintainer_of: group) }

    let(:current_user) { maintainer }

    it { is_expected.to be_nil }
  end

  context 'when the user is anonymous' do
    let(:current_user) { nil }

    it { is_expected.to be_nil }
  end

  context 'when workforce hierarchies are not licensed' do
    before do
      stub_licensed_features(workforce_hierarchies: false)
    end

    it { is_expected.to be_nil }
  end

  context 'when the instance is not GitLab.com' do
    before do
      stub_saas_features(workforce_hierarchies: false)
    end

    it { is_expected.to be_nil }
  end

  context 'when the Workday integration feature flag is disabled' do
    before do
      stub_feature_flags(workday_integration: false)
    end

    it { is_expected.to be_nil }
  end

  context 'when the group has no hierarchy' do
    let_it_be(:group) { create(:group, owners: owner) }

    it { is_expected.to be_empty }
  end

  context 'when the group is a subgroup of the tenant' do
    let_it_be(:subgroup) { create(:group, parent: hierarchy.group) }

    let(:query) do
      graphql_query_for(
        :group, { fullPath: subgroup.full_path }, query_graphql_field(:workforceSyncDefects, arguments, fields)
      )
    end

    it { is_expected.to be_nil }
  end
end
