# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::GitlabSubscriptions::MemberManagement::MemberApprovalResolver, feature_category: :seat_cost_management do
  include GraphqlHelpers

  let(:feature_setting) { true }
  let_it_be(:license) { create(:license, plan: License::ULTIMATE_PLAN) }
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project) }
  let_it_be(:current_user) { create(:user) }
  let(:parent) { group }

  subject(:result) { resolve(described_class, obj: parent, ctx: { current_user: current_user }) }

  it 'requires read_member_approval on the group or project from a granular token', :aggregate_failures do
    directives = described_class.directives.select { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directives.map { |d| d.arguments[:permissions] }).to all(eq(%w[read_member_approval]))
    expect(directives.map { |d| d.arguments[:boundary] }).to all(eq('itself'))
    expect(directives.map { |d| d.arguments[:boundary_type] }).to contain_exactly('group', 'project')
    expect(directives.map { |d| d.arguments[:assignable_when] }).to all(eq(%w[self_managed]))
  end

  describe '#resolve' do
    before do
      stub_application_setting(enable_member_promotion_management: feature_setting)
      allow(License).to receive(:current).and_return(license)
    end

    shared_examples 'queries member approvals' do
      let_it_be(:member_approvals) do
        [
          create(:gitlab_subscription_member_management_member_approval,
            member_namespace: members.first.member_namespace, member: members.first),
          create(:gitlab_subscription_member_management_member_approval,
            member_namespace: members.second.member_namespace, member: members.second)
        ]
      end

      context 'when user has permission to query' do
        before do
          parent.add_owner(current_user)
        end

        it 'returns the member_approvals' do
          expect(result).to match_array(member_approvals)
        end
      end

      context 'when user is an administrator', :enable_admin_mode do
        let(:current_user) { create(:admin) }

        it 'returns the member_approvals' do
          expect(result).to match_array(member_approvals)
        end
      end

      context 'when user does not have permission' do
        it 'returns nil' do
          expect(result).to be_nil
        end
      end

      context 'when the owner cannot read member approvals' do
        before do
          parent.add_owner(current_user)
          stub_ability(current_user, parent, read_member_approval: false)
        end

        it 'returns nil' do
          expect(result).to be_nil
        end
      end
    end

    context 'when promotion management is applicable' do
      context 'when called from group' do
        let(:parent) { group }
        let_it_be(:members) do
          create_list(:group_member, 2, group: group, access_level: Gitlab::Access::GUEST)
        end

        it_behaves_like 'queries member approvals'

        context 'when user is a maintainer' do
          before_all do
            group.add_maintainer(current_user)
          end

          it 'returns nil' do
            expect(result).to be_nil
          end
        end

        context 'when user has a custom role with the admin_group_member ability' do
          let_it_be(:member_role) { create(:member_role, :guest, namespace: group, admin_group_member: true) }

          before do
            stub_licensed_features(custom_roles: true)
            create(:group_member, :guest, group: group, user: current_user, member_role: member_role)
          end

          it 'returns the member approvals' do
            approval = create(:gitlab_subscription_member_management_member_approval,
              member_namespace: members.first.member_namespace, member: members.first)

            expect(result).to contain_exactly(approval)
          end
        end
      end

      context 'when called from project' do
        let(:parent) { project }
        let_it_be(:members) do
          create_list(:project_member, 2, project: project, access_level: Gitlab::Access::GUEST)
        end

        it_behaves_like 'queries member approvals'

        context 'when user is a maintainer' do
          before_all do
            project.add_maintainer(current_user)
          end

          it 'returns the member approvals' do
            approval = create(:gitlab_subscription_member_management_member_approval,
              member_namespace: members.first.member_namespace, member: members.first)

            expect(result).to contain_exactly(approval)
          end
        end

        context 'when user is a developer' do
          before_all do
            project.add_developer(current_user)
          end

          it 'returns nil' do
            expect(result).to be_nil
          end
        end
      end

      context 'when called on a different object' do
        let(:parent) { create(:user) }

        it 'raises ResourceNotAvailable error' do
          expect_graphql_error_to_be_created(Gitlab::Graphql::Errors::ResourceNotAvailable) do
            result
          end
        end
      end
    end
  end
end
