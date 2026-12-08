# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GroupsFinder, feature_category: :groups_and_projects do
  include AdminModeHelper
  using RSpec::Parameterized::TableSyntax

  describe '#execute' do
    let(:user) { create(:user) }

    describe 'root level groups' do
      where(:user_type, :params, :results) do
        nil | { all_available: true } | %i[public_group user_public_group]
        nil | { all_available: false } | %i[public_group user_public_group]
        nil | {} | %i[public_group user_public_group]

        :regular | { all_available: true } | %i[public_group internal_group user_public_group user_internal_group
          user_private_group]
        :regular | { all_available: false } | %i[user_public_group user_internal_group user_private_group]
        :regular | {} | %i[public_group internal_group user_public_group user_internal_group user_private_group]
        :regular | { min_access_level: Gitlab::Access::DEVELOPER } | %i[user_public_group user_internal_group user_private_group]

        :external | { all_available: true } | %i[public_group user_public_group user_internal_group user_private_group]
        :external | { all_available: false } | %i[user_public_group user_internal_group user_private_group]
        :external | {} | %i[public_group user_public_group user_internal_group user_private_group]

        :admin_without_admin_mode | { all_available: true } | %i[public_group internal_group user_public_group
          user_internal_group user_private_group]
        :admin_without_admin_mode | { all_available: false } | %i[user_public_group user_internal_group user_private_group]
        :admin_without_admin_mode | {} | %i[public_group internal_group user_public_group user_internal_group user_private_group]

        :admin_with_admin_mode | { all_available: true } | %i[public_group internal_group private_group user_public_group
          user_internal_group user_private_group]
        :admin_with_admin_mode | { all_available: false } | %i[user_public_group user_internal_group user_private_group]
        :admin_with_admin_mode | {} | %i[public_group internal_group private_group user_public_group user_internal_group
          user_private_group]
      end

      with_them do
        before do
          # Fixme: Because of an issue: https://github.com/tomykaira/rspec-parameterized/issues/8#issuecomment-381888428
          # The groups need to be created here, not with let syntax, and also compared by name and not ids

          @groups = {
            private_group: create(:group, :private, name: 'private_group'),
            internal_group: create(:group, :internal, name: 'internal_group'),
            public_group: create(:group, :public, name: 'public_group'),

            user_private_group: create(:group, :private, name: 'user_private_group'),
            user_internal_group: create(:group, :internal, name: 'user_internal_group'),
            user_public_group: create(:group, :public, name: 'user_public_group')
          }

          if user_type
            user =
              case user_type
              when :regular
                create(:user)
              when :external
                create(:user, external: true)
              when :admin_without_admin_mode
                create(:user, :admin)
              when :admin_with_admin_mode
                admin = create(:user, :admin)
                enable_admin_mode!(admin)
                admin
              end
            @groups.values_at(:user_private_group, :user_internal_group, :user_public_group).each do |group|
              group.add_developer(user)
            end
          end
        end

        subject { described_class.new(User.last, params).execute.to_a }

        it { is_expected.to match_array(@groups.values_at(*results)) }
      end
    end

    context 'subgroups' do
      let(:user) { create(:user) }
      let!(:parent_group) { create(:group, :public) }
      let!(:public_subgroup) { create(:group, :public, parent: parent_group) }
      let!(:internal_subgroup) { create(:group, :internal, parent: parent_group) }
      let!(:private_subgroup) { create(:group, :private, parent: parent_group) }

      context 'with [nil] parent' do
        it 'returns only top-level groups' do
          expect(described_class.new(user, parent: [nil]).execute).to contain_exactly(parent_group)
        end
      end

      context 'without a user' do
        it 'only returns parent and public subgroups' do
          expect(described_class.new(nil).execute).to contain_exactly(parent_group, public_subgroup)
        end
      end

      context 'with a user' do
        subject { described_class.new(user).execute }

        it 'returns parent, public, and internal subgroups' do
          is_expected.to contain_exactly(parent_group, public_subgroup, internal_subgroup)
        end

        context 'being member' do
          it 'returns parent, public subgroups, internal subgroups, and private subgroups user is member of' do
            private_subgroup.add_guest(user)

            is_expected.to contain_exactly(parent_group, public_subgroup, internal_subgroup, private_subgroup)
          end
        end

        context 'parent group private' do
          before do
            parent_group.update_attribute(:visibility_level, Gitlab::VisibilityLevel::PRIVATE)
          end

          context 'being member of parent group' do
            it 'returns all subgroups' do
              parent_group.add_guest(user)

              is_expected.to contain_exactly(parent_group, public_subgroup, internal_subgroup, private_subgroup)
            end
          end

          context 'authorized to private project' do
            context 'project one level deep' do
              let!(:subproject) { create(:project, :private, namespace: private_subgroup) }

              before do
                subproject.add_guest(user)
              end

              it 'includes the subgroup of the project' do
                is_expected.to include(private_subgroup)
              end

              it 'does not include private subgroups deeper down' do
                subsubgroup = create(:group, :private, parent: private_subgroup)

                is_expected.not_to include(subsubgroup)
              end
            end

            context 'project two levels deep' do
              let!(:private_subsubgroup) { create(:group, :private, parent: private_subgroup) }
              let!(:subsubproject) { create(:project, :private, namespace: private_subsubgroup) }

              before do
                subsubproject.add_guest(user)
              end

              it 'returns all the ancestor groups' do
                is_expected.to include(private_subsubgroup, private_subgroup, parent_group)
              end

              it 'returns the groups for a given parent' do
                expect(described_class.new(user, parent: parent_group).execute).to include(private_subgroup)
              end
            end
          end

          context 'being minimal access member of parent group' do
            it 'do not return group with minimal_access access' do
              create(:group_member, :minimal_access, user: user, source: parent_group)

              is_expected.to contain_exactly(public_subgroup, internal_subgroup)
            end
          end
        end
      end
    end

    context 'with include parent group descendants' do
      let_it_be(:user) { create(:user) }
      let_it_be(:parent_group) { create(:group, :public) }
      let_it_be(:public_subgroup) { create(:group, :public, parent: parent_group) }
      let_it_be(:internal_sub_subgroup) { create(:group, :internal, parent: public_subgroup) }
      let_it_be(:private_sub_subgroup) { create(:group, :private, parent: public_subgroup) }
      let_it_be(:public_sub_subgroup) { create(:group, :public, parent: public_subgroup) }
      let_it_be(:invited_to_group) { create(:group, :public) }
      let_it_be(:invited_to_subgroup) { create(:group, :public) }

      let(:params) { { include_parent_descendants: true, parent: parent_group } }

      before do
        parent_group.shared_with_groups << invited_to_group
        public_subgroup.shared_with_groups << invited_to_subgroup
      end

      context 'with nil parent' do
        before do
          params[:parent] = nil
        end

        it 'returns all accessible groups' do
          expect(described_class.new(user, params).execute).to contain_exactly(
            parent_group,
            public_subgroup,
            internal_sub_subgroup,
            public_sub_subgroup,
            invited_to_group,
            invited_to_subgroup
          )
        end
      end

      context 'without a user' do
        it 'only returns the group public descendants' do
          expect(described_class.new(nil, params).execute).to contain_exactly(
            public_subgroup,
            public_sub_subgroup
          )
        end
      end

      context 'when a user is present' do
        it 'returns the group public and internal descendants' do
          expect(described_class.new(user, params).execute).to contain_exactly(
            public_subgroup,
            public_sub_subgroup,
            internal_sub_subgroup
          )
        end
      end

      context 'when a parent group member is present' do
        before_all do
          parent_group.add_developer(user)
        end

        it 'returns all group descendants' do
          expect(described_class.new(user, params).execute).to contain_exactly(
            public_subgroup,
            public_sub_subgroup,
            internal_sub_subgroup,
            private_sub_subgroup
          )
        end

        context 'when include shared groups is set' do
          before do
            params[:include_parent_shared_groups] = true
          end

          it 'returns all group descendants with shared groups' do
            expect(described_class.new(user, params).execute).to contain_exactly(
              public_subgroup,
              public_sub_subgroup,
              internal_sub_subgroup,
              private_sub_subgroup,
              invited_to_group
            )
          end
        end
      end
    end

    context 'with a private parent group' do
      let_it_be(:user) { create(:user) }
      let_it_be(:root_group) { create(:group, :private) }
      let_it_be_with_reload(:parent_group) { create(:group, :private, parent: root_group) }
      let_it_be(:child_group) { create(:group, :private, parent: parent_group) }
      let_it_be(:grandchild_group) { create(:group, :private, parent: child_group) }
      let_it_be(:other_child_group) { create(:group, :private, parent: parent_group) }
      let_it_be(:sharing_group) { create(:group, :private) }
      let_it_be(:unrelated_group) { create(:group, :private) }
      let_it_be(:unrelated_subgroup) { create(:group, :private, parent: unrelated_group) }

      let(:params) do
        { parent: parent_group, all_available: all_available, include_parent_descendants: include_parent_descendants }
      end

      subject(:groups) { described_class.new(user, params).execute }

      shared_examples 'returns only the descendants the user is authorized to see' do
        context 'when the user is not a member' do
          it { is_expected.to be_empty }
        end

        context 'when the user is a direct member of the parent group' do
          before do
            parent_group.add_guest(user)
          end

          it { is_expected.to match_array(visible_descendants) }
        end

        context 'when the user inherits membership from an ancestor' do
          before do
            root_group.add_guest(user)
          end

          it { is_expected.to match_array(visible_descendants) }
        end

        context 'when the parent group is shared with a group the user is a member of' do
          before do
            sharing_group.add_guest(user)
            create(:group_group_link, :guest, shared_group: parent_group, shared_with_group: sharing_group)
          end

          it { is_expected.to match_array(visible_descendants) }
        end

        context 'when an ancestor is shared with a group the user is a member of' do
          before do
            sharing_group.add_guest(user)
            create(:group_group_link, :guest, shared_group: root_group, shared_with_group: sharing_group)
          end

          it { is_expected.to match_array(visible_descendants) }
        end

        context 'when the user is only a member of one child group' do
          before do
            child_group.add_guest(user)
          end

          it { is_expected.to match_array(visible_descendants - [other_child_group]) }
        end

        context 'when the user has only requested access to the parent group' do
          before do
            create(:group_member, :guest, :access_request, source: parent_group, user: user)
          end

          it { is_expected.to be_empty }
        end

        context 'when the user is invited to the parent group' do
          before do
            create(:group_member, :guest, :invited, source: parent_group, invite_email: user.email)
          end

          it { is_expected.to be_empty }
        end

        context 'when the user membership in the parent group is awaiting' do
          before do
            create(:group_member, :guest, :awaiting, source: parent_group, user: user)
          end

          it { is_expected.to match_array(visible_descendants) }
        end

        context 'when the user membership in the sharing group is awaiting' do
          before do
            create(:group_member, :guest, :awaiting, source: sharing_group, user: user)
            create(:group_group_link, :guest, shared_group: parent_group, shared_with_group: sharing_group)
          end

          it { is_expected.to match_array(visible_descendants) }
        end

        context 'when the user is blocked' do
          let(:user) { create(:user, :blocked) }

          before do
            parent_group.add_guest(user)
          end

          it { is_expected.to match_array(visible_descendants) }
        end

        context 'when the user is an admin who is not a member and all_available is false', :enable_admin_mode do
          let(:user) { create(:admin) }
          let(:all_available) { false }

          it { is_expected.to be_empty }
        end

        context 'when the user is an organization owner who is not a member' do
          let(:user) { create(:user, owner_of: parent_group.organization) }

          it { is_expected.to be_empty }
        end

        context 'when the user is also a member of a group outside the parent' do
          before do
            parent_group.add_guest(user)
            unrelated_group.add_guest(user)
          end

          it 'returns no groups outside the parent' do
            expect(groups).to match_array(visible_descendants)
            expect(groups).not_to include(root_group, parent_group, unrelated_group, unrelated_subgroup)
          end
        end
      end

      where(:all_available, :include_parent_descendants, :visible_descendants) do
        false | true  | lazy { [child_group, grandchild_group, other_child_group] }
        false | false | lazy { [child_group, other_child_group] }
        true  | true  | lazy { [child_group, grandchild_group, other_child_group] }
        true  | false | lazy { [child_group, other_child_group] }
      end

      with_them do
        it_behaves_like 'returns only the descendants the user is authorized to see'
      end

      context 'when groups_finder_parent_member_fast_path is disabled' do
        let(:all_available) { true }
        let(:include_parent_descendants) { true }
        let(:visible_descendants) { [child_group, grandchild_group, other_child_group] }

        before do
          stub_feature_flags(groups_finder_parent_member_fast_path: false)
        end

        it_behaves_like 'returns only the descendants the user is authorized to see'
      end

      context 'when the user is not a member of the parent group' do
        let(:all_available) { true }
        let(:include_parent_descendants) { true }

        before do
          allow(user).to receive(:authorized_groups).and_call_original
        end

        it 'falls back to the authorized groups query' do
          groups.to_a

          expect(user).to have_received(:authorized_groups)
        end
      end

      context 'when the user membership in the parent group is awaiting' do
        let(:all_available) { true }
        let(:include_parent_descendants) { true }

        before do
          create(:group_member, :guest, :awaiting, source: parent_group, user: user)
          allow(user).to receive(:authorized_groups).and_call_original
        end

        it 'falls back to the authorized groups query' do
          groups.to_a

          expect(user).to have_received(:authorized_groups)
        end
      end

      context 'when the user inherits membership from an ancestor' do
        let(:all_available) { true }
        let(:include_parent_descendants) { true }

        before do
          root_group.add_guest(user)
          allow(user).to receive(:authorized_groups).and_call_original
        end

        it 'skips the authorized groups query' do
          groups.to_a

          expect(user).not_to have_received(:authorized_groups)
        end
      end

      context 'when the user is a member of the parent group' do
        let(:all_available) { true }
        let(:include_parent_descendants) { true }

        before do
          parent_group.add_guest(user)
          allow(user).to receive(:authorized_groups).and_call_original
        end

        it 'skips the authorized groups query' do
          groups.to_a

          expect(user).not_to have_received(:authorized_groups)
        end

        context 'when groups_finder_parent_member_fast_path is disabled' do
          before do
            stub_feature_flags(groups_finder_parent_member_fast_path: false)
          end

          it 'falls back to the authorized groups query' do
            groups.to_a

            expect(user).to have_received(:authorized_groups)
          end
        end

        context 'when include_parent_shared_groups is true' do
          let_it_be(:public_invited_group) { create(:group, :public) }
          let_it_be(:private_invited_group) { create(:group, :private) }

          let(:params) { super().merge(include_parent_shared_groups: true) }

          before do
            create(:group_group_link, shared_group: parent_group, shared_with_group: public_invited_group)
            create(:group_group_link, shared_group: parent_group, shared_with_group: private_invited_group)
          end

          it 'returns the descendants and only the shared groups the user can see' do
            expect(groups).to contain_exactly(child_group, grandchild_group, other_child_group, public_invited_group)
          end
        end
      end
    end

    context 'with search' do
      let_it_be(:parent_group) { create(:group, :public, name: 'Parent Group') }
      let_it_be(:test_group) { create(:group, :public, path: 'test-path') }

      it 'returns all groups with matching title' do
        expect(described_class.new(user, { search: 'parent' }).execute).to contain_exactly(parent_group)
      end

      it 'returns all groups with matching path' do
        expect(described_class.new(user, { search: 'test' }).execute).to contain_exactly(test_group)
      end

      it 'does not search in full path if parent is set' do
        matching_subgroup = create(:group, parent: parent_group, path: "#{parent_group.path}-subgroup")

        expect(described_class.new(user, { search: 'parent', parent: parent_group }).execute).to contain_exactly(matching_subgroup)
      end

      context 'with group descendants' do
        let_it_be(:sub_group) { create(:group, :public, name: 'Sub Group', parent: parent_group) }

        let(:params) { { search: parent_group.path } }

        it 'searches in full path if descendant groups are not included' do
          params[:include_parent_descendants] = false

          expect(described_class.new(user, params).execute).to contain_exactly(parent_group, sub_group)
        end
      end
    end

    context 'with filter_group_ids' do
      let_it_be(:group_one) { create(:group, :public, name: 'group_one') }
      let_it_be(:group_two) { create(:group, :public, name: 'group_two') }
      let_it_be(:group_three) { create(:group, :public, name: 'group_three') }

      subject { described_class.new(user, { filter_group_ids: [group_one.id, group_three.id] }).execute }

      it 'returns only the groups listed in the filter' do
        is_expected.to contain_exactly(group_one, group_three)
      end
    end

    context 'with group ids' do
      let_it_be(:group_one) { create(:group, :public, name: 'group_one') }
      let_it_be(:group_two) { create(:group, :public, name: 'group_two') }
      let_it_be(:group_three) { create(:group, :public, name: 'group_three') }

      subject { described_class.new(user, { ids: [group_one.id, group_three.id] }).execute }

      it 'returns only the groups listed in the list of ids' do
        is_expected.to contain_exactly(group_one, group_three)
      end
    end

    context 'with top level groups only' do
      let_it_be(:group_one) { create(:group, :public, name: 'group_one') }
      let_it_be(:group_two) { create(:group, :public, name: 'group_two', parent: group_one) }
      let_it_be(:group_three) { create(:group, :public, name: 'group_three', parent: group_one) }

      subject { described_class.new(user, { top_level_only: true }).execute }

      it 'returns only top level groups' do
        is_expected.to contain_exactly(group_one)
      end
    end

    context 'with marked_for_deletion_on' do
      let_it_be(:deletion_date) { Date.parse('2024-01-01') }
      let_it_be(:different_date) { Date.parse('2024-02-01') }
      let_it_be(:group_with_schedule) do
        create(:group_with_deletion_schedule, marked_for_deletion_on: deletion_date)
      end

      let_it_be(:group_with_different_date) do
        create(:group_with_deletion_schedule, marked_for_deletion_on: different_date)
      end

      it 'filters groups by marked_for_deletion_on' do
        result = described_class.new(user, { marked_for_deletion_on: deletion_date }).execute

        expect(result).to include(group_with_schedule)
        expect(result).not_to include(group_with_different_date)
      end

      it 'does not filter by marked_for_deletion_on when parameter is not provided' do
        result = described_class.new(user, {}).execute

        expect(result).to include(group_with_schedule)
        expect(result).to include(group_with_different_date)
      end
    end

    context 'with archived' do
      let_it_be(:non_archived) { create(:group) }
      let_it_be(:non_archived_subgroup) { create(:group, parent: non_archived) }

      let_it_be(:archived_group) { create(:group, :archived) }
      let_it_be(:archived_subgroup_with_non_archived_parent) { create(:group, :archived, parent: non_archived) }
      let_it_be(:non_archived_subgroup_with_archived_parent) { create(:group, parent: archived_group) }

      where(:archived, :result) do
        nil   | lazy { [non_archived, non_archived_subgroup, archived_group, archived_subgroup_with_non_archived_parent, non_archived_subgroup_with_archived_parent] }
        false | lazy { [non_archived, non_archived_subgroup] }
        true  | lazy { [archived_group, archived_subgroup_with_non_archived_parent, non_archived_subgroup_with_archived_parent] }
      end

      with_them do
        let(:params) { { archived: archived } }

        subject { described_class.new(nil, params).execute.to_a }

        it { is_expected.to match_array(result) }
      end
    end

    context 'with organization' do
      let_it_be(:organization_user) { create(:organization_user) }
      let_it_be(:organization) { organization_user.organization }
      let_it_be(:other_organization) { create(:organization) }
      let_it_be(:user) { organization_user.user }
      let_it_be(:public_group) { create(:group, name: 'public-group', organization: organization, developers: user) }
      let_it_be(:outside_organization_group) { create(:group, organization: other_organization, developers: user) }
      let_it_be(:private_group) { create(:group, :private, name: 'private-group', organization: organization, developers: user) }
      let_it_be(:no_access_group_in_org) { create(:group, :private, name: 'no-access', organization: organization) }

      let(:current_user) { user }
      let(:params) { { organization: organization } }
      let(:finder) { described_class.new(current_user, params) }

      subject(:result) { finder.execute.to_a }

      context 'when user is only authorized to read the public group' do
        let(:current_user) { create(:user) }

        it { is_expected.to contain_exactly(public_group) }
      end

      it 'return all groups inside the organization' do
        expect(result).to contain_exactly(public_group, private_group)
      end
    end

    context 'with include_ancestors' do
      let_it_be(:user) { create(:user) }

      let_it_be(:parent_group) { create(:group, :public) }
      let_it_be(:public_subgroup) { create(:group, :public, parent: parent_group) }
      let_it_be(:public_subgroup2) { create(:group, :public, parent: parent_group) }
      let_it_be(:private_subgroup1) { create(:group, :private, parent: parent_group) }
      let_it_be(:internal_sub_subgroup) { create(:group, :internal, parent: public_subgroup) }
      let_it_be(:public_sub_subgroup) { create(:group, :public, parent: public_subgroup) }
      let_it_be(:private_subgroup2) { create(:group, :private, parent: parent_group) }
      let_it_be(:private_sub_subgroup) { create(:group, :private, parent: private_subgroup2) }
      let_it_be(:private_sub_sub_subgroup) { create(:group, :private, parent: private_sub_subgroup) }

      context 'if include_ancestors is true' do
        let(:params) { { include_ancestors: true } }

        it 'returns ancestors of user groups' do
          private_sub_subgroup.add_developer(user)

          expect(described_class.new(user, params).execute).to contain_exactly(
            parent_group,
            public_subgroup,
            public_subgroup2,
            internal_sub_subgroup,
            public_sub_subgroup,
            private_subgroup2,
            private_sub_subgroup,
            private_sub_sub_subgroup
          )
        end

        it 'returns subgroup if user is member of project of subgroup' do
          project = create(:project, :private, namespace: private_sub_subgroup)
          project.add_developer(user)

          expect(described_class.new(user, params).execute).to contain_exactly(
            parent_group,
            public_subgroup,
            public_subgroup2,
            internal_sub_subgroup,
            public_sub_subgroup,
            private_subgroup2,
            private_sub_subgroup
          )
        end

        it 'returns only groups related to user groups if all_available is false' do
          params[:all_available] = false
          private_sub_subgroup.add_developer(user)

          expect(described_class.new(user, params).execute).to contain_exactly(
            parent_group,
            private_subgroup2,
            private_sub_subgroup,
            private_sub_sub_subgroup
          )
        end
      end

      context 'if include_ancestors is false' do
        let(:params) { { include_ancestors: false } }

        it 'does not return private ancestors of user groups' do
          private_sub_subgroup.add_developer(user)

          expect(described_class.new(user, params).execute).to contain_exactly(
            parent_group,
            public_subgroup,
            public_subgroup2,
            internal_sub_subgroup,
            public_sub_subgroup,
            private_sub_subgroup,
            private_sub_sub_subgroup
          )
        end

        it "returns project's ancestor groups if user is member of project" do
          project = create(:project, :private, namespace: private_sub_subgroup)
          project.add_developer(user)

          expect(described_class.new(user, params).execute).to contain_exactly(
            parent_group,
            public_subgroup,
            public_subgroup2,
            internal_sub_subgroup,
            public_sub_subgroup,
            private_sub_subgroup,
            private_subgroup2
          )
        end

        it 'returns only user groups and their descendants if all_available is false' do
          params[:all_available] = false
          private_sub_subgroup.add_developer(user)

          expect(described_class.new(user, params).execute).to contain_exactly(
            private_sub_subgroup,
            private_sub_sub_subgroup
          )
        end
      end
    end

    context 'with active' do
      let_it_be(:active_group) { create(:group, :public) }
      let_it_be(:marked_for_deletion_group) { create(:group_with_deletion_schedule, :public) }
      let_it_be(:archived_group) do
        create(:group, :public, namespace_settings: create(:namespace_settings, archived: true))
      end

      subject { described_class.new(nil, params).execute.to_a }

      context 'when true' do
        let(:params) { { active: true } }

        it 'returns active projects only' do
          is_expected.to contain_exactly(active_group)
        end
      end

      context 'when false' do
        let(:params) { { active: false } }

        it 'returns inactive projects only' do
          is_expected.to contain_exactly(archived_group, marked_for_deletion_group)
        end
      end
    end

    context 'with aimed_for_deletion' do
      let_it_be(:group_aimed_for_deletion) do
        create(:group_with_deletion_schedule, :public)
      end

      let_it_be(:group_not_aimed_for_deletion) do
        create(:group, :public)
      end

      subject(:groups) { described_class.new(nil, params).execute.to_a }

      context 'when true' do
        let(:params) { { aimed_for_deletion: true } }

        it 'returns only groups aimed for deletion' do
          expect(groups).to contain_exactly(group_aimed_for_deletion)
        end
      end

      context 'when false' do
        let(:params) { { aimed_for_deletion: false } }

        it 'returns only groups not aimed for deletion' do
          expect(groups).to contain_exactly(group_not_aimed_for_deletion)
        end
      end

      context 'when nil' do
        let(:params) { {} }

        it 'returns all groups' do
          expect(groups).to contain_exactly(group_aimed_for_deletion, group_not_aimed_for_deletion)
        end
      end

      context 'return subgroup' do
        let_it_be(:parent_group) do
          create(:group_with_deletion_schedule, :public)
        end

        let_it_be(:subgroup) do
          create(:group, :public, parent: parent_group)
        end

        subject(:result) do
          described_class.new(nil, aimed_for_deletion: true).execute
        end

        it 'return subgroups of groups' do
          expect(result).to include(subgroup)
        end
      end

      context 'not return subgroup' do
        let_it_be(:parent_group) do
          create(:group_with_deletion_schedule, :public)
        end

        let_it_be(:subgroup) do
          create(:group, :public, parent: parent_group)
        end

        subject(:result) do
          described_class.new(nil, aimed_for_deletion: false).execute
        end

        it 'does not return subgroups of groups aimed for deletion' do
          expect(result).not_to include(subgroup)
        end
      end
    end

    describe 'group sorting' do
      let_it_be(:all_groups) { create_list(:group, 3, :public) }

      subject(:result) { described_class.new(nil, params).execute.to_a }

      where(:field, :direction, :sorted_groups) do
        'id'   | 'asc'  | lazy { all_groups.sort_by(&:id) }
        'id'   | 'desc' | lazy { all_groups.sort_by(&:id).reverse }
        'name' | 'asc'  | lazy { all_groups.sort_by(&:name) }
        'name' | 'desc' | lazy { all_groups.sort_by(&:name).reverse }
        'path' | 'asc'  | lazy { all_groups.sort_by(&:path) }
        'path' | 'desc' | lazy { all_groups.sort_by(&:path).reverse }
      end

      with_them do
        let(:sort) { "#{field}_#{direction}" }
        let(:params) { { sort: sort } }

        it { is_expected.to eq(sorted_groups) }
      end
    end

    describe 'sorting by similarity' do
      # Named so the closest match is the older record, which makes similarity
      # ordering distinguishable from the `id_desc` fallback.
      let_it_be(:member) { create(:user) }
      let_it_be(:closest_match) { create(:group, :private, name: 'alpha', path: 'alpha', developers: member) }
      let_it_be(:weaker_match) do
        create(:group, :private, name: 'alpha beta gamma', path: 'alpha-beta-gamma', developers: member)
      end

      let(:base_params) { { sort: 'similarity', search: 'alpha', allow_similarity_sort: true } }
      let(:params) { base_params.merge(all_available: false) }

      subject(:result) { described_class.new(member, params).execute.to_a }

      it 'ranks the closest match first' do
        expect(result).to eq([closest_match, weaker_match])
      end

      context 'when scoped to owned groups' do
        let_it_be(:owned_closest_match) do
          create(:group, :private, name: 'alpha owned', path: 'alpha-owned', owners: member)
        end

        let_it_be(:owned_weaker_match) do
          create(:group, :private, name: 'alpha owned beta gamma', path: 'alpha-owned-beta-gamma', owners: member)
        end

        let(:params) { base_params.merge(owned: true) }

        it 'ranks the closest match first' do
          expect(result).to eq([owned_closest_match, owned_weaker_match])
        end
      end

      context 'when scoped by minimum access level' do
        let(:params) { base_params.merge(min_access_level: Gitlab::Access::DEVELOPER) }

        it 'ranks the closest match first' do
          expect(result).to eq([closest_match, weaker_match])
        end
      end

      context 'when all available groups are requested' do
        let(:params) { base_params.merge(all_available: true) }

        it 'falls back to id_desc' do
          expect(result).to eq([weaker_match, closest_match])
        end
      end

      context 'when the user can read all groups' do
        let_it_be(:admin) { create(:admin) }

        let(:params) { base_params.merge(all_available: true) }

        subject(:result) { described_class.new(admin, params).execute.to_a }

        before do
          enable_admin_mode!(admin)
        end

        it 'falls back to id_desc' do
          expect(result).to eq([weaker_match, closest_match])
        end
      end

      context 'when filtered to public groups only' do
        let_it_be(:public_closest_match) { create(:group, :public, name: 'alpha public', path: 'alpha-public') }
        let_it_be(:public_weaker_match) do
          create(:group, :public, name: 'alpha public beta gamma', path: 'alpha-public-beta-gamma')
        end

        let(:params) { base_params.merge(all_available: false, visibility: 'public') }

        it 'falls back to id_desc' do
          expect(result).to eq([public_weaker_match, public_closest_match])
        end
      end
    end

    describe 'with_statistics' do
      let_it_be(:group) { create(:group, :public) }

      context 'when true' do
        it 'loads project statistics' do
          first_group = described_class.new(user, { all_available: true, with_statistics: true }).execute.first

          expect(first_group.storage_size).to eq(0)
        end
      end

      context 'when false' do
        it 'does not load project statistics' do
          first_group = described_class.new(user, { all_available: true, with_statistics: false }).execute.first

          expect(first_group).not_to respond_to(:storage_size)
        end
      end
    end

    describe 'with visibility' do
      let_it_be(:private_group) { create(:group, :private) }
      let_it_be(:internal_group) { create(:group, :internal) }
      let_it_be(:public_group) { create(:group, :public) }

      let(:current_user) { user }

      subject { described_class.new(current_user, params).execute }

      before do
        private_group.add_owner(user)
      end

      context 'when filtering by single value' do
        context 'when filtering by public only' do
          let(:params) { { visibility: Gitlab::VisibilityLevel::PUBLIC } }

          it { is_expected.to contain_exactly(public_group) }
        end

        context 'when filtering by internal only' do
          let(:params) { { visibility: Gitlab::VisibilityLevel::INTERNAL } }

          it { is_expected.to contain_exactly(internal_group) }
        end

        context 'when filtering by private only' do
          let(:params) { { visibility: Gitlab::VisibilityLevel::PRIVATE } }

          it { is_expected.to contain_exactly(private_group) }
        end
      end

      context 'when filtering by multiple values' do
        let(:params) { { visibility: [Gitlab::VisibilityLevel::PUBLIC, Gitlab::VisibilityLevel::INTERNAL] } }

        it { is_expected.to contain_exactly(public_group, internal_group) }
      end

      context 'when filtering by integer value' do
        let(:params) { { visibility: 0 } }

        it { is_expected.to contain_exactly(private_group) }
      end

      context 'when user is unauthenticated' do
        let(:current_user) { nil }
        let(:params) { { visibility: Gitlab::VisibilityLevel.values } }

        it { is_expected.to contain_exactly(public_group) }
      end

      context 'when user is external' do
        let(:current_user) { create(:user, :external) }
        let(:params) { { visibility: Gitlab::VisibilityLevel.values } }

        it { is_expected.to contain_exactly(public_group) }
      end
    end
  end
end
