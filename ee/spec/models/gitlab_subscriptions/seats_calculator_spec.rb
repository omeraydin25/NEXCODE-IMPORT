# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::SeatsCalculator, :click_house, :saas, feature_category: :seat_cost_management do
  let_it_be_with_refind(:organization) { create(:organization) }
  let_it_be_with_refind(:root_namespace) { create(:group, organization: organization) }
  let_it_be(:project) { create(:project, group: root_namespace) }
  let_it_be(:owner) { create(:user) }
  let_it_be(:guest) { create(:user) }
  let_it_be(:user) { create(:user) }

  before_all do
    root_namespace.add_owner(owner)
    root_namespace.add_guest(guest)
  end

  before do
    insert_users_to_click_house(User.all)
    insert_members_to_click_house(Member.all)
  end

  def seat_user_ids(base: [], planner: [], free: [])
    { base_seat_user_ids: base, planner_seat_user_ids: planner, free_seat_user_ids: free }
  end

  def empty_seat_user_ids
    seat_user_ids
  end

  def reload_namespace_traversal_paths_dict
    ClickHouse::Client.execute('SYSTEM RELOAD DICTIONARY namespace_traversal_paths_dict',
      click_house_admin_database)
  end

  describe '.execute' do
    it 'logs with a namespace' do
      allow(::ClickHouse::Client).to receive(:select).and_wrap_original do |original, *args|
        expect(::Gitlab::ApplicationContext.current['meta.feature_category']).to eq('seat_cost_management')
        expect(::Gitlab::ApplicationContext.current['meta.gl_root_namespace_id']).to eq(root_namespace.id)

        original.call(*args)
      end

      described_class.execute(root_namespace)
    end

    it 'logs with an organization' do
      allow(::ClickHouse::Client).to receive(:select).and_wrap_original do |original, *args|
        expect(::Gitlab::ApplicationContext.current['meta.feature_category']).to eq('seat_cost_management')
        expect(::Gitlab::ApplicationContext.current['meta.organization_id']).to eq(organization.id)

        original.call(*args)
      end

      described_class.execute(organization)
    end

    context 'for direct memberships' do
      let(:hierarchy_root) { root_namespace }

      subject(:result) { described_class.execute(hierarchy_root)[:direct_memberships] }

      context 'with an ultimate subscription' do
        before_all do
          subscription = create(:gitlab_subscription, :ultimate, namespace: root_namespace)
          create(:organization_gitlab_subscription, organization: organization, gitlab_subscription: subscription)
        end

        it 'gives a total seat count' do
          expect(result).to eq(seat_user_ids(base: [owner.id], free: [guest.id]))
        end

        it 'counts planners as planner seats' do
          member = root_namespace.add_planner(user)
          insert_members_to_click_house([member])

          expect(result).to eq(seat_user_ids(base: [owner.id], planner: [user.id], free: [guest.id]))
        end

        it 'counts users with a billable custom role as base seats' do
          custom_role = create(:member_role, :billable, namespace: root_namespace)
          member = create(:group_member, :guest, group: root_namespace, user: user, member_role: custom_role)
          insert_member_roles_to_click_house([custom_role])
          insert_members_to_click_house([member])

          expect(result).to match(seat_user_ids(base: contain_exactly(owner.id, user.id), free: [guest.id]))
        end

        it 'counts users with a non-billable custom role as free seats' do
          custom_role = create(:member_role, :non_billable, namespace: root_namespace)
          member = create(:group_member, :guest, group: root_namespace, user: user, member_role: custom_role)
          insert_member_roles_to_click_house([custom_role])
          insert_members_to_click_house([member])

          expect(result).to match(seat_user_ids(base: [owner.id], free: contain_exactly(guest.id, user.id)))
        end

        it 'counts minimal access based custom billable roles as free seats' do
          custom_role = create(:member_role, :billable, :minimal_access, namespace: root_namespace)
          member = create(:group_member, :minimal_access, group: root_namespace, user: user, member_role: custom_role)
          insert_member_roles_to_click_house([custom_role])
          insert_members_to_click_house([member])

          expect(result).to match(seat_user_ids(base: [owner.id], free: contain_exactly(guest.id, user.id)))
        end

        it 'counts users switching from a billable custom role to a non-billable standard role as free seats' do
          custom_role = create(:member_role, :billable, namespace: root_namespace)
          member = create(:group_member, :guest, group: root_namespace, user: user, member_role: custom_role)
          insert_member_roles_to_click_house([custom_role])
          insert_members_to_click_house([member])
          member.update!(member_role: nil)
          insert_members_to_click_house([member])

          expect(result).to match(seat_user_ids(base: [owner.id], free: contain_exactly(guest.id, user.id)))
        end

        it 'uses the highest role across all memberships in the hierarchy' do
          subgroup = create(:group, parent: root_namespace)
          member = subgroup.add_developer(guest)
          insert_members_to_click_house([member])

          expect(result).to match(seat_user_ids(base: contain_exactly(owner.id, guest.id)))
        end

        it 'counts memberships in projects' do
          member = project.add_guest(user)
          insert_members_to_click_house([member])

          expect(result).to match(seat_user_ids(base: [owner.id], free: contain_exactly(guest.id, user.id)))
        end

        it 'takes the highest membership for each user across projects and groups' do
          member_a = root_namespace.add_guest(user)
          member_b = project.add_planner(user)
          insert_members_to_click_house([member_a, member_b])

          expect(result).to eq(seat_user_ids(base: [owner.id], planner: [user.id], free: [guest.id]))
        end

        it 'does not count members awaiting approval' do
          member = create(:group_member, :developer, :awaiting, group: root_namespace, user: user)
          insert_members_to_click_house([member])

          expect(result).to eq(seat_user_ids(base: [owner.id], free: [guest.id]))
        end

        it 'does not count access requests' do
          member = create(:group_member, :developer, :access_request, group: root_namespace, user: user)
          insert_members_to_click_house([member])

          expect(result).to eq(seat_user_ids(base: [owner.id], free: [guest.id]))
        end

        it 'counts approved access requests' do
          member = create(:group_member, :developer, :access_request, group: root_namespace, user: user)
          insert_members_to_click_house([member])
          member.accept_request(owner)
          insert_members_to_click_house([member])

          expect(result).to match(seat_user_ids(base: contain_exactly(owner.id, user.id), free: [guest.id]))
        end

        it 'does not count invitations' do
          member = create(:group_member, :developer, :invited, group: root_namespace)
          insert_members_to_click_house([member])

          expect(result).to eq(seat_user_ids(base: [owner.id], free: [guest.id]))
        end

        it 'counts accepted invitations' do
          member = create(:group_member, :developer, :invited, group: root_namespace)
          insert_members_to_click_house([member])
          new_user = build(:user)
          member.accept_invite!(new_user)
          insert_members_to_click_house([member])
          insert_users_to_click_house([new_user])

          expect(result).to match(seat_user_ids(base: contain_exactly(owner.id, new_user.id), free: [guest.id]))
        end

        it 'does not count users banned from the namespace' do
          member = root_namespace.add_developer(user)
          ban = create(:namespace_ban, namespace: root_namespace, user: user)
          insert_members_to_click_house([member])
          insert_namespace_bans_to_click_house([ban])

          expect(result).to eq(seat_user_ids(base: [owner.id], free: [guest.id]))
        end

        it 'does not count blocked users' do
          blocked = create(:user, :blocked)
          member = root_namespace.add_developer(blocked)
          insert_users_to_click_house([blocked])
          insert_members_to_click_house([member])

          expect(result).to eq(seat_user_ids(base: [owner.id], free: [guest.id]))
        end

        it 'does not count bot users' do
          bot = create(:user, :project_bot)
          member = root_namespace.add_developer(bot)
          insert_users_to_click_house([bot])
          insert_members_to_click_house([member])

          expect(result).to eq(seat_user_ids(base: [owner.id], free: [guest.id]))
        end

        it 'deduplicates member rows in ClickHouse' do
          member = root_namespace.add_developer(user)
          insert_members_to_click_house([member])
          member.update!(access_level: ::Gitlab::Access::GUEST)
          insert_members_to_click_house([member])

          expect(result).to match(seat_user_ids(base: [owner.id], free: contain_exactly(guest.id, user.id)))
        end

        it 'ignores deleted member rows in ClickHouse' do
          member = root_namespace.add_developer(user)
          insert_members_to_click_house([member])
          member.destroy!
          insert_members_to_click_house([member])

          expect(result).to eq(seat_user_ids(base: [owner.id], free: [guest.id]))
        end

        it 'ignores deleted namespace ban rows in ClickHouse' do
          member = root_namespace.add_developer(user)
          ban = create(:namespace_ban, namespace: root_namespace, user: user)
          insert_members_to_click_house([member])
          insert_namespace_bans_to_click_house([ban])
          ban.destroy!
          insert_namespace_bans_to_click_house([ban])

          expect(result).to match(seat_user_ids(base: contain_exactly(owner.id, user.id), free: [guest.id]))
        end

        it 'deduplicates member role rows in ClickHouse' do
          custom_role = create(:member_role, :billable, namespace: root_namespace)
          member = create(:group_member, :guest, group: root_namespace, user: user, member_role: custom_role)
          insert_member_roles_to_click_house([custom_role])
          insert_members_to_click_house([member])
          revoked_permissions = custom_role.enabled_permissions.keys.index_with(false)
          custom_role.update!(revoked_permissions.merge(read_code: true))
          insert_member_roles_to_click_house([custom_role])

          expect(result).to match(seat_user_ids(base: [owner.id], free: contain_exactly(guest.id, user.id)))
        end

        it 'deduplicates user rows in ClickHouse' do
          new_user = create(:user)
          member = root_namespace.add_developer(new_user)
          insert_users_to_click_house([new_user])
          insert_members_to_click_house([member])
          new_user.block!
          insert_users_to_click_house([new_user])

          expect(result).to eq(seat_user_ids(base: [owner.id], free: [guest.id]))
        end

        it 'ignores deleted user rows in ClickHouse' do
          new_user = create(:user)
          member = root_namespace.add_developer(new_user)
          insert_users_to_click_house([new_user])
          insert_members_to_click_house([member])
          new_user.destroy!
          insert_users_to_click_house([new_user])

          expect(result).to eq(seat_user_ids(base: [owner.id], free: [guest.id]))
        end

        context 'for an organization' do
          let(:hierarchy_root) { organization }

          it 'gives a total seat count' do
            expect(result).to eq(seat_user_ids(base: [owner.id], free: [guest.id]))
          end

          it 'does not include seats in other organizations' do
            other_org = create(:organization)
            other_root_namespace = create(:group, organization: other_org)
            other_owner = create(:user)
            member = other_root_namespace.add_owner(other_owner)
            insert_users_to_click_house([other_owner])
            insert_members_to_click_house([member])

            expect(result).to eq(seat_user_ids(base: [owner.id], free: [guest.id]))
          end

          it 'counts seats properly across multiple top level groups' do
            other_root_namespace = create(:group, organization: organization)
            member_a = other_root_namespace.add_owner(owner)
            member_b = other_root_namespace.add_guest(guest)
            member_c = root_namespace.add_developer(user)
            member_d = other_root_namespace.add_guest(user)
            insert_members_to_click_house([member_a, member_b, member_c, member_d])

            expect(result).to match(seat_user_ids(base: contain_exactly(owner.id, user.id), free: [guest.id]))
          end

          it 'takes the highest membership across multiple namespace hierarchies within an organization' do
            other_root_namespace = create(:group, organization: organization)
            subgroup = create(:group, parent: root_namespace)
            member_a = subgroup.add_maintainer(user)
            member_b = other_root_namespace.add_planner(user)
            insert_members_to_click_house([member_a, member_b])

            expect(result).to match(seat_user_ids(base: contain_exactly(owner.id, user.id), free: [guest.id]))
          end

          it 'handles bans when there are multiple top level groups in an organization' do
            other_root_namespace = create(:group, organization: organization)
            subgroup = create(:group, parent: other_root_namespace)
            member_a = root_namespace.add_planner(user)
            member_b = subgroup.add_maintainer(user)
            ban = create(:namespace_ban, namespace: other_root_namespace, user: user)
            insert_members_to_click_house([member_a, member_b])
            insert_namespace_bans_to_click_house([ban])

            expect(result).to eq(seat_user_ids(base: [owner.id], planner: [user.id], free: [guest.id]))
          end
        end
      end

      context 'with a premium subscription' do
        before_all do
          subscription = create(:gitlab_subscription, :premium, namespace: root_namespace)
          create(:organization_gitlab_subscription, organization: organization, gitlab_subscription: subscription)
        end

        it 'counts guests and planners as base seats' do
          member = root_namespace.add_planner(user)
          insert_members_to_click_house([member])

          expect(result).to match(seat_user_ids(base: contain_exactly(owner.id, user.id, guest.id)))
        end

        it 'counts minimal access as a free seat' do
          member = root_namespace.add_member(user, ::Gitlab::Access::MINIMAL_ACCESS)
          insert_members_to_click_house([member])

          expect(result).to match(seat_user_ids(base: contain_exactly(owner.id, guest.id), free: [user.id]))
        end

        context 'for an organization' do
          let(:hierarchy_root) { organization }

          it 'counts guests and planners as base seats' do
            member = root_namespace.add_planner(user)
            insert_members_to_click_house([member])

            expect(result).to match(seat_user_ids(base: contain_exactly(owner.id, user.id, guest.id)))
          end
        end
      end

      context 'without a subscription' do
        it 'counts seats as if on a premium subscription' do
          member = root_namespace.add_member(user, ::Gitlab::Access::MINIMAL_ACCESS)
          insert_members_to_click_house([member])

          expect(result).to match(seat_user_ids(base: contain_exactly(owner.id, guest.id), free: [user.id]))
        end

        context 'for an organization' do
          let(:hierarchy_root) { organization }

          it 'counts seats as if on a premium subscription' do
            member = root_namespace.add_member(user, ::Gitlab::Access::MINIMAL_ACCESS)
            insert_members_to_click_house([member])

            expect(result).to match(seat_user_ids(base: contain_exactly(owner.id, guest.id), free: [user.id]))
          end
        end
      end
    end

    shared_context 'with an invited group in the namespace traversal paths' do
      let_it_be(:invited_group_parent) { create(:group) }
      let_it_be(:invited_group) { create(:group, parent: invited_group_parent) }

      # namespace_traversal_paths_dict caches lookups and outlives table truncation,
      # so reload it after inserting paths and again after each example
      before do
        insert_namespace_traversal_paths_to_click_house([invited_group])
        reload_namespace_traversal_paths_dict
      end

      after do
        ClickHouse::Client.execute('TRUNCATE TABLE namespace_traversal_paths', :main)
        reload_namespace_traversal_paths_dict
      end
    end

    shared_examples 'billable members of invited groups' do
      context 'with an ultimate subscription' do
        before_all do
          subscription = create(:gitlab_subscription, :ultimate, namespace: root_namespace)
          create(:organization_gitlab_subscription, organization: organization, gitlab_subscription: subscription)
        end

        it 'counts members of the invited group' do
          member = invited_group.add_developer(user)
          link = create_link(invited_group)
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(seat_user_ids(base: [user.id]))
        end

        it 'counts inherited members of the invited group' do
          member = invited_group_parent.add_developer(user)
          link = create_link(invited_group)
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(seat_user_ids(base: [user.id]))
        end

        it "does not count members of the invited group's subgroups" do
          invited_subgroup = create(:group, parent: invited_group)
          member = invited_subgroup.add_developer(user)
          link = create_link(invited_group)
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(empty_seat_user_ids)
        end

        it 'counts members of groups invited within subgroups' do
          subgroup = create(:group, parent: root_namespace)
          member = invited_group.add_developer(user)
          link = create_link(invited_group, namespace: subgroup)
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(seat_user_ids(base: [user.id]))
        end

        it 'counts members of invited groups inside the hierarchy' do
          subgroup = create(:group, parent: root_namespace)
          member = subgroup.add_developer(user)
          link = create_link(subgroup)
          insert_members_to_click_house([member])
          insert_links([link])
          insert_namespace_traversal_paths_to_click_house([subgroup])
          reload_namespace_traversal_paths_dict

          expect(result).to match(seat_user_ids(base: contain_exactly(owner.id, user.id), free: [guest.id]))
        end

        it 'does not count invited groups missing from the namespace traversal paths' do
          unreplicated_group = create(:group)
          member = unreplicated_group.add_developer(user)
          link = create_link(unreplicated_group)
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(empty_seat_user_ids)
        end

        it 'does not count groups invited outside the hierarchy' do
          member = invited_group.add_developer(user)
          link = create_link(invited_group, namespace: create(:group))
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(empty_seat_user_ids)
        end

        it 'counts members with guest access as free seats' do
          member = invited_group.add_guest(user)
          link = create_link(invited_group)
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(seat_user_ids(free: [user.id]))
        end

        it 'counts members invited with a planner link as planner seats' do
          member = invited_group.add_developer(user)
          link = create_link(invited_group, :planner)
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(seat_user_ids(planner: [user.id]))
        end

        it 'counts guests with a billable custom role invited with a link above guest as base seats' do
          custom_role = create(:member_role, :billable, namespace: invited_group_parent)
          member = create(:group_member, :guest, group: invited_group, user: user, member_role: custom_role)
          link = create_link(invited_group)
          insert_member_roles_to_click_house([custom_role])
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(seat_user_ids(base: [user.id]))
        end

        it 'counts planners with a billable custom role invited with a link above guest as planner seats' do
          custom_role = create(:member_role, :billable, :planner, namespace: invited_group_parent)
          member = create(:group_member, :planner, group: invited_group, user: user, member_role: custom_role)
          link = create_link(invited_group)
          insert_member_roles_to_click_house([custom_role])
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(seat_user_ids(planner: [user.id]))
        end

        it 'counts guests with a billable custom role invited with a guest link as free seats' do
          custom_role = create(:member_role, :billable, namespace: invited_group_parent)
          member = create(:group_member, :guest, group: invited_group, user: user, member_role: custom_role)
          link = create_link(invited_group, :guest)
          insert_member_roles_to_click_house([custom_role])
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(seat_user_ids(free: [user.id]))
        end

        it 'counts guests with a non-billable custom role in the invited group as free seats' do
          custom_role = create(:member_role, :non_billable, namespace: invited_group_parent)
          member = create(:group_member, :guest, group: invited_group, user: user, member_role: custom_role)
          link = create_link(invited_group)
          insert_member_roles_to_click_house([custom_role])
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(seat_user_ids(free: [user.id]))
        end

        it 'does not count minimal access members of the invited group' do
          member = create(:group_member, :minimal_access, group: invited_group_parent, user: user)
          link = create_link(invited_group)
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(empty_seat_user_ids)
        end

        it 'does not count members of the invited group awaiting approval' do
          member = create(:group_member, :developer, :awaiting, group: invited_group, user: user)
          link = create_link(invited_group)
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(empty_seat_user_ids)
        end

        it 'does not count access requests to the invited group' do
          member = create(:group_member, :developer, :access_request, group: invited_group, user: user)
          link = create_link(invited_group)
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(empty_seat_user_ids)
        end

        it 'does not count invitations to the invited group' do
          member = create(:group_member, :developer, :invited, group: invited_group)
          link = create_link(invited_group)
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(empty_seat_user_ids)
        end

        it 'does not count blocked users in the invited group' do
          blocked = create(:user, :blocked)
          member = invited_group.add_developer(blocked)
          link = create_link(invited_group)
          insert_users_to_click_house([blocked])
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(empty_seat_user_ids)
        end

        it 'does not count bot users in the invited group' do
          bot = create(:user, :project_bot)
          member = invited_group.add_developer(bot)
          link = create_link(invited_group)
          insert_users_to_click_house([bot])
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(empty_seat_user_ids)
        end

        it 'does not count users banned from the top level group' do
          member = invited_group.add_developer(user)
          link = create_link(invited_group)
          ban = create(:namespace_ban, namespace: root_namespace, user: user)
          insert_members_to_click_house([member])
          insert_links([link])
          insert_namespace_bans_to_click_house([ban])

          expect(result).to eq(empty_seat_user_ids)
        end

        it 'does not count users banned from the top level group when invited within a subgroup' do
          subgroup = create(:group, parent: root_namespace)
          member = invited_group.add_developer(user)
          link = create_link(invited_group, namespace: subgroup)
          ban = create(:namespace_ban, namespace: root_namespace, user: user)
          insert_members_to_click_house([member])
          insert_links([link])
          insert_namespace_bans_to_click_house([ban])

          expect(result).to eq(empty_seat_user_ids)
        end

        it "counts users banned from the invited group's top level group" do
          member = invited_group.add_developer(user)
          link = create_link(invited_group)
          ban = create(:namespace_ban, namespace: invited_group_parent, user: user)
          insert_members_to_click_house([member])
          insert_links([link])
          insert_namespace_bans_to_click_house([ban])

          expect(result).to eq(seat_user_ids(base: [user.id]))
        end

        it 'counts users once across multiple invited groups' do
          other_invited_group = create(:group)
          member_a = invited_group.add_developer(user)
          member_b = other_invited_group.add_developer(user)
          link_a = create_link(invited_group)
          link_b = create_link(other_invited_group)
          insert_members_to_click_house([member_a, member_b])
          insert_links([link_a, link_b])
          insert_namespace_traversal_paths_to_click_house([other_invited_group])
          reload_namespace_traversal_paths_dict

          expect(result).to eq(seat_user_ids(base: [user.id]))
        end

        it 'uses the highest role across links in the hierarchy' do
          subgroup = create(:group, parent: root_namespace)
          member = invited_group.add_developer(user)
          link_a = create_link(invited_group, :planner)
          link_b = create_link(invited_group, namespace: subgroup)
          insert_members_to_click_house([member])
          insert_links([link_a, link_b])

          expect(result).to eq(seat_user_ids(base: [user.id]))
        end

        it 'deduplicates link rows in ClickHouse' do
          member = invited_group.add_developer(user)
          link = create_link(invited_group)
          insert_members_to_click_house([member])
          insert_links([link])
          link.update!(group_access: ::Gitlab::Access::PLANNER)
          insert_links([link])

          expect(result).to eq(seat_user_ids(planner: [user.id]))
        end

        it 'ignores deleted link rows in ClickHouse' do
          member = invited_group.add_developer(user)
          link = create_link(invited_group)
          insert_members_to_click_house([member])
          insert_links([link])
          link.destroy!
          insert_links([link])

          expect(result).to eq(empty_seat_user_ids)
        end

        it 'counts approved access requests to the invited group' do
          member = create(:group_member, :developer, :access_request, group: invited_group, user: user)
          link = create_link(invited_group)
          insert_members_to_click_house([member])
          insert_links([link])
          member.accept_request(owner)
          insert_members_to_click_house([member])

          expect(result).to eq(seat_user_ids(base: [user.id]))
        end

        it 'counts accepted invitations to the invited group' do
          member = create(:group_member, :developer, :invited, group: invited_group)
          link = create_link(invited_group)
          insert_members_to_click_house([member])
          insert_links([link])
          new_user = build(:user)
          member.accept_invite!(new_user)
          insert_members_to_click_house([member])
          insert_users_to_click_house([new_user])

          expect(result).to eq(seat_user_ids(base: [new_user.id]))
        end

        it 'deduplicates member rows of the invited group in ClickHouse' do
          member = invited_group.add_developer(user)
          link = create_link(invited_group)
          insert_members_to_click_house([member])
          insert_links([link])
          member.update!(access_level: ::Gitlab::Access::GUEST)
          insert_members_to_click_house([member])

          expect(result).to eq(seat_user_ids(free: [user.id]))
        end

        it 'ignores deleted member rows of the invited group in ClickHouse' do
          member = invited_group.add_developer(user)
          link = create_link(invited_group)
          insert_members_to_click_house([member])
          insert_links([link])
          member.destroy!
          insert_members_to_click_house([member])

          expect(result).to eq(empty_seat_user_ids)
        end

        it 'deduplicates member role rows of the invited group in ClickHouse' do
          custom_role = create(:member_role, :billable, namespace: invited_group_parent)
          member = create(:group_member, :guest, group: invited_group, user: user, member_role: custom_role)
          link = create_link(invited_group)
          insert_member_roles_to_click_house([custom_role])
          insert_members_to_click_house([member])
          insert_links([link])
          revoked_permissions = custom_role.enabled_permissions.keys.index_with(false)
          custom_role.update!(revoked_permissions.merge(read_code: true))
          insert_member_roles_to_click_house([custom_role])

          expect(result).to eq(seat_user_ids(free: [user.id]))
        end

        it 'counts guests switching from a billable custom role to a standard role as free seats' do
          custom_role = create(:member_role, :billable, namespace: invited_group_parent)
          member = create(:group_member, :guest, group: invited_group, user: user, member_role: custom_role)
          link = create_link(invited_group)
          insert_member_roles_to_click_house([custom_role])
          insert_members_to_click_house([member])
          insert_links([link])
          member.update!(member_role: nil)
          insert_members_to_click_house([member])

          expect(result).to eq(seat_user_ids(free: [user.id]))
        end

        it 'ignores deleted namespace ban rows in ClickHouse' do
          member = invited_group.add_developer(user)
          link = create_link(invited_group)
          ban = create(:namespace_ban, namespace: root_namespace, user: user)
          insert_members_to_click_house([member])
          insert_links([link])
          insert_namespace_bans_to_click_house([ban])
          ban.destroy!
          insert_namespace_bans_to_click_house([ban])

          expect(result).to eq(seat_user_ids(base: [user.id]))
        end

        it 'deduplicates user rows in ClickHouse' do
          new_user = create(:user)
          member = invited_group.add_developer(new_user)
          link = create_link(invited_group)
          insert_users_to_click_house([new_user])
          insert_members_to_click_house([member])
          insert_links([link])
          new_user.block!
          insert_users_to_click_house([new_user])

          expect(result).to eq(empty_seat_user_ids)
        end

        it 'ignores deleted user rows in ClickHouse' do
          new_user = create(:user)
          member = invited_group.add_developer(new_user)
          link = create_link(invited_group)
          insert_users_to_click_house([new_user])
          insert_members_to_click_house([member])
          insert_links([link])
          new_user.destroy!
          insert_users_to_click_house([new_user])

          expect(result).to eq(empty_seat_user_ids)
        end

        context 'for an organization' do
          let(:hierarchy_root) { organization }

          it 'counts users banned from another top level group in the organization' do
            other_root_namespace = create(:group, organization: organization)
            member = invited_group.add_developer(user)
            link = create_link(invited_group)
            ban = create(:namespace_ban, namespace: other_root_namespace, user: user)
            insert_members_to_click_house([member])
            insert_links([link])
            insert_namespace_bans_to_click_house([ban])

            expect(result).to eq(seat_user_ids(base: [user.id]))
          end

          it 'uses the highest role across links in multiple top level groups in an organization' do
            other_root_namespace = create(:group, organization: organization)
            member = invited_group.add_developer(user)
            link_a = create_link(invited_group, :planner)
            link_b = create_link(invited_group, namespace: other_root_namespace)
            insert_members_to_click_house([member])
            insert_links([link_a, link_b])

            expect(result).to eq(seat_user_ids(base: [user.id]))
          end
        end
      end

      context 'with a premium subscription' do
        before_all do
          subscription = create(:gitlab_subscription, :premium, namespace: root_namespace)
          create(:organization_gitlab_subscription, organization: organization, gitlab_subscription: subscription)
        end

        it 'counts members with guest access as base seats' do
          member = invited_group.add_guest(user)
          link = create_link(invited_group)
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(seat_user_ids(base: [user.id]))
        end

        it 'counts members invited with a planner link as base seats' do
          member = invited_group.add_developer(user)
          link = create_link(invited_group, :planner)
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(seat_user_ids(base: [user.id]))
        end
      end

      context 'without a subscription' do
        it 'counts seats as if on a premium subscription' do
          member = invited_group.add_guest(user)
          link = create_link(invited_group)
          insert_members_to_click_house([member])
          insert_links([link])

          expect(result).to eq(seat_user_ids(base: [user.id]))
        end
      end
    end

    context 'for groups invited to projects' do
      include_context 'with an invited group in the namespace traversal paths'

      let(:hierarchy_root) { root_namespace }

      subject(:result) { described_class.execute(hierarchy_root)[:project_group_links] }

      def create_link(group, *traits, namespace: root_namespace, **attributes)
        shared_project = create(:project, namespace: namespace)
        create(:project_group_link, *traits, project: shared_project, group: group, **attributes)
      end

      def insert_links(links)
        insert_project_group_links_to_click_house(links)
      end

      it_behaves_like 'billable members of invited groups'
    end

    context 'for groups invited to groups' do
      include_context 'with an invited group in the namespace traversal paths'

      let(:hierarchy_root) { root_namespace }

      subject(:result) { described_class.execute(hierarchy_root)[:group_group_links] }

      def create_link(group, *traits, namespace: root_namespace, **attributes)
        create(:group_group_link, *traits, shared_group: namespace, shared_with_group: group, **attributes)
      end

      def insert_links(links)
        insert_group_group_links_to_click_house(links)
      end

      it_behaves_like 'billable members of invited groups'

      context 'with an ultimate subscription' do
        before_all do
          subscription = create(:gitlab_subscription, :ultimate, namespace: root_namespace)
          create(:organization_gitlab_subscription, organization: organization, gitlab_subscription: subscription)
        end

        it 'counts members invited with a guest link as free seats' do
          member = invited_group.add_developer(user)
          link = create(:group_group_link, :guest, shared_group: root_namespace, shared_with_group: invited_group)
          insert_members_to_click_house([member])
          insert_group_group_links_to_click_house([link])

          expect(result).to eq(seat_user_ids(free: [user.id]))
        end

        it 'counts guests with a billable custom role invited with a guest link with a custom role as base seats' do
          custom_role = create(:member_role, :billable, namespace: invited_group_parent)
          link_role = create(:member_role, :non_billable, namespace: root_namespace)
          member = create(:group_member, :guest, group: invited_group, user: user, member_role: custom_role)
          link = create(:group_group_link, :guest, shared_group: root_namespace, shared_with_group: invited_group,
            member_role: link_role)
          insert_member_roles_to_click_house([custom_role])
          insert_members_to_click_house([member])
          insert_group_group_links_to_click_house([link])

          expect(result).to eq(seat_user_ids(base: [user.id]))
        end

        it 'counts guests invited with a guest link with a custom role as free seats' do
          link_role = create(:member_role, :billable, namespace: root_namespace)
          member = invited_group.add_guest(user)
          link = create(:group_group_link, :guest, shared_group: root_namespace, shared_with_group: invited_group,
            member_role: link_role)
          insert_members_to_click_house([member])
          insert_group_group_links_to_click_house([link])

          expect(result).to eq(seat_user_ids(free: [user.id]))
        end

        it 'counts developers invited with a guest link with a billable custom role as free seats' do
          link_role = create(:member_role, :billable, namespace: root_namespace)
          member = invited_group.add_developer(user)
          link = create(:group_group_link, :guest, shared_group: root_namespace, shared_with_group: invited_group,
            member_role: link_role)
          insert_members_to_click_house([member])
          insert_group_group_links_to_click_house([link])

          expect(result).to eq(seat_user_ids(free: [user.id]))
        end

        it 'counts guests with a billable custom role invited with a billable custom guest link as base seats' do
          custom_role = create(:member_role, :billable, namespace: invited_group_parent)
          link_role = create(:member_role, :billable, namespace: root_namespace)
          member = create(:group_member, :guest, group: invited_group, user: user, member_role: custom_role)
          link = create(:group_group_link, :guest, shared_group: root_namespace, shared_with_group: invited_group,
            member_role: link_role)
          insert_member_roles_to_click_house([custom_role])
          insert_members_to_click_house([member])
          insert_group_group_links_to_click_house([link])

          expect(result).to eq(seat_user_ids(base: [user.id]))
        end

        it 'counts developers and billable custom guests invited with a custom developer link as base seats' do
          guest_user = create(:user)
          custom_role = create(:member_role, :billable, namespace: invited_group_parent)
          link_role = create(:member_role, :developer, namespace: root_namespace)
          developer_member = invited_group.add_developer(user)
          guest_member = create(:group_member, :guest, group: invited_group, user: guest_user, member_role: custom_role)
          link = create(:group_group_link, shared_group: root_namespace, shared_with_group: invited_group,
            member_role: link_role)
          insert_users_to_click_house([guest_user])
          insert_member_roles_to_click_house([custom_role])
          insert_members_to_click_house([developer_member, guest_member])
          insert_group_group_links_to_click_house([link])

          expect(result).to match(seat_user_ids(base: contain_exactly(user.id, guest_user.id)))
        end

        it 'counts members invited with a minimal access link as free seats' do
          stub_licensed_features(minimal_access_role: true)
          member = invited_group.add_developer(user)
          link = create(:group_group_link, shared_group: root_namespace, shared_with_group: invited_group,
            group_access: ::Gitlab::Access::MINIMAL_ACCESS)
          insert_members_to_click_house([member])
          insert_group_group_links_to_click_house([link])

          expect(result).to eq(seat_user_ids(free: [user.id]))
        end

        it 'counts guests with a billable custom role invited with a custom minimal access link as free seats' do
          stub_licensed_features(minimal_access_role: true)
          custom_role = create(:member_role, :billable, namespace: invited_group_parent)
          link_role = create(:member_role, :minimal_access, namespace: root_namespace)
          member = create(:group_member, :guest, group: invited_group, user: user, member_role: custom_role)
          link = create(:group_group_link, shared_group: root_namespace, shared_with_group: invited_group,
            group_access: ::Gitlab::Access::MINIMAL_ACCESS, member_role: link_role)
          insert_member_roles_to_click_house([custom_role])
          insert_members_to_click_house([member])
          insert_group_group_links_to_click_house([link])

          expect(result).to eq(seat_user_ids(free: [user.id]))
        end

        it 'counts guests with a billable custom role as free seats after a guest link loses its custom role' do
          custom_role = create(:member_role, :billable, namespace: invited_group_parent)
          link_role = create(:member_role, :non_billable, namespace: root_namespace)
          member = create(:group_member, :guest, group: invited_group, user: user, member_role: custom_role)
          link = create(:group_group_link, :guest, shared_group: root_namespace, shared_with_group: invited_group,
            member_role: link_role)
          insert_member_roles_to_click_house([custom_role])
          insert_members_to_click_house([member])
          insert_group_group_links_to_click_house([link])
          link.update!(member_role: nil)
          insert_group_group_links_to_click_house([link])

          expect(result).to eq(seat_user_ids(free: [user.id]))
        end
      end

      context 'with a premium subscription' do
        before_all do
          subscription = create(:gitlab_subscription, :premium, namespace: root_namespace)
          create(:organization_gitlab_subscription, organization: organization, gitlab_subscription: subscription)
        end

        it 'counts members invited with a guest link as base seats' do
          member = invited_group.add_developer(user)
          link = create(:group_group_link, :guest, shared_group: root_namespace, shared_with_group: invited_group)
          insert_members_to_click_house([member])
          insert_group_group_links_to_click_house([link])

          expect(result).to eq(seat_user_ids(base: [user.id]))
        end

        it 'counts members invited with a minimal access link as base seats' do
          stub_licensed_features(minimal_access_role: true)
          member = invited_group.add_developer(user)
          link = create(:group_group_link, shared_group: root_namespace, shared_with_group: invited_group,
            group_access: ::Gitlab::Access::MINIMAL_ACCESS)
          insert_members_to_click_house([member])
          insert_group_group_links_to_click_house([link])

          expect(result).to eq(seat_user_ids(base: [user.id]))
        end
      end
    end
  end
end
