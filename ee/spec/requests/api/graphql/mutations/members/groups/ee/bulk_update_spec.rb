# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'GroupMemberBulkUpdate', feature_category: :groups_and_projects do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:user) }
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:group_member) { create(:group_member, :minimal_access, group: group, user: user) }
  let_it_be(:mutation_name) { :group_member_bulk_update }

  let(:input_params) do
    {
      'group_id' => group.to_global_id.to_s,
      'user_ids' => [user.to_global_id.to_s],
      'access_level' => 'GUEST'
    }
  end

  let(:mutation) { graphql_mutation(mutation_name, input_params) }
  let(:mutation_response) { graphql_mutation_response(mutation_name) }

  before do
    stub_licensed_features(minimal_access_role: true)
  end

  before_all do
    group.add_owner(current_user)
  end

  it 'updates the members with minimal access' do
    post_graphql_mutation(mutation, current_user: current_user)

    new_access_level = mutation_response['groupMembers'].first['accessLevel']['integerValue']
    expect(response).to have_gitlab_http_status(:success)
    expect(mutation_response['errors']).to be_empty
    expect(new_access_level).to eq(Gitlab::Access::GUEST)
  end

  context 'when the group is LDAP-synced' do
    let_it_be(:ldap_group) { create(:group) }
    let_it_be(:ldap_group_link) do
      create(:ldap_group_link, group: ldap_group, cn: 'devs', group_access: Gitlab::Access::DEVELOPER)
    end

    let_it_be(:manual_member) { create(:group_member, :developer, group: ldap_group) }
    let_it_be(:ldap_member) { create(:group_member, :developer, group: ldap_group, ldap: true) }

    let(:input_params) do
      {
        'group_id' => ldap_group.to_global_id.to_s,
        'user_ids' => [member.user.to_global_id.to_s],
        'access_level' => 'GUEST'
      }
    end

    before_all do
      ldap_group.add_owner(current_user)
    end

    before do
      allow(Gitlab.config.ldap).to receive(:enabled).and_return(true)
      stub_licensed_features(ldap_group_sync: true)
    end

    context 'with a member added by hand' do
      let(:member) { manual_member }

      it 'updates the member' do
        post_graphql_mutation(mutation, current_user: current_user)

        expect(response).to have_gitlab_http_status(:success)
        expect(mutation_response['errors']).to be_empty
        expect(member.reload.access_level).to eq(Gitlab::Access::GUEST)
      end
    end

    context 'with an LDAP member that is not overridden' do
      let(:member) { ldap_member }

      it 'does not update the member' do
        post_graphql_mutation(mutation, current_user: current_user)

        expect(mutation_response['errors']).to include('Unable to update members, please check user permissions.')
        expect(member.reload.access_level).to eq(Gitlab::Access::DEVELOPER)
      end
    end
  end

  context 'with promotion management feature' do
    let_it_be_with_refind(:source) { create(:group) }
    let(:source_id_key) { 'group_id' }
    let(:response_member_field) { "groupMembers" }

    it_behaves_like 'promotion management for members bulk update'
  end

  context 'with the seat assignment model', :saas, :aggregate_failures do
    let_it_be(:root_group) { create(:group, :seat_assignment_model_enabled) }
    let_it_be_with_refind(:source) { create(:group, parent: root_group) }

    let(:source_id_key) { 'group_id' }
    let(:response_member_field) { 'groupMembers' }

    it_behaves_like 'seat type enforcement for members bulk update'
  end
end
