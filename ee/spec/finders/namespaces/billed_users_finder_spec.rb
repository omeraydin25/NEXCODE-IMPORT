# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Namespaces::BilledUsersFinder, feature_category: :subscription_management do
  describe '#execute' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, namespace: group) }
    let_it_be(:group_developer) do
      group.add_developer(create(:user)).tap do |new_member|
        project.add_developer(new_member.user)
      end.user
    end

    let_it_be(:project_developer) { project.add_developer(create(:user)).user }
    let_it_be(:group_guest) { group.add_guest(create(:user)).user }
    let_it_be(:project_guest) { project.add_guest(create(:user)).user }
    let_it_be(:invited_group) { create(:group) }
    let_it_be(:invited_developer) { invited_group.add_developer(create(:user)).user }

    before_all do
      group.add_maintainer(create(:user, :project_bot))
      project.add_maintainer(create(:user, :project_bot))
      create(:group_group_link, { shared_with_group: invited_group, shared_group: group })
      create(:project_group_link, project: project, group: invited_group)
    end

    subject(:billed_user_ids) { described_class.new(group).execute }

    it 'returns a breakdown of billable user ids' do
      resulting_keys = [
        :user_ids,
        :group_member_user_ids,
        :project_member_user_ids,
        :shared_group_user_ids,
        :shared_project_user_ids
      ]

      expect(billed_user_ids.keys).to eq(resulting_keys)
    end

    context 'when including guests' do
      it 'includes distinct active users', :aggregate_failures do
        result_user_ids = [
          group_guest.id,
          project_guest.id,
          group_developer.id,
          project_developer.id,
          invited_developer.id
        ]
        expect(billed_user_ids[:user_ids]).to match_array(result_user_ids)
        expect(billed_user_ids[:group_member_user_ids]).to match_array([group_guest.id, group_developer.id])
        project_member_user_ids = [project_guest.id, project_developer.id, group_developer.id]
        expect(billed_user_ids[:project_member_user_ids]).to match_array(project_member_user_ids)
        expect(billed_user_ids[:shared_group_user_ids]).to match_array([invited_developer.id])
        expect(billed_user_ids[:shared_project_user_ids]).to match_array([invited_developer.id])
      end
    end

    context 'when excluding guests' do
      subject(:billed_user_ids) { described_class.new(group, exclude_guests: true).execute }

      it 'includes distinct active users', :aggregate_failures do
        expect(billed_user_ids[:user_ids])
          .to match_array([group_developer.id, project_developer.id, invited_developer.id])
        expect(billed_user_ids[:group_member_user_ids]).to match_array([group_developer.id])
        expect(billed_user_ids[:project_member_user_ids]).to match_array([project_developer.id, group_developer.id])
        expect(billed_user_ids[:shared_group_user_ids]).to match_array([invited_developer.id])
        expect(billed_user_ids[:shared_project_user_ids]).to match_array([invited_developer.id])
      end
    end

    context 'with user_ids' do
      let_it_be(:outsider) { create(:user) }
      let_it_be(:unlisted_invited_developer) { invited_group.add_developer(create(:user)).user }
      let_it_be(:listed_bot) { group.add_maintainer(create(:user, :project_bot)).user }

      let(:listed_user_ids) { [group_guest.id, project_developer.id, invited_developer.id, outsider.id, listed_bot.id] }

      subject(:billed_user_ids) { described_class.new(group, user_ids: listed_user_ids).execute }

      it 'includes only the listed billed users', :aggregate_failures do
        expect(billed_user_ids[:user_ids])
          .to match_array([group_guest.id, project_developer.id, invited_developer.id])
        expect(billed_user_ids[:group_member_user_ids]).to match_array([group_guest.id])
        expect(billed_user_ids[:project_member_user_ids]).to match_array([project_developer.id])
        expect(billed_user_ids[:shared_group_user_ids]).to match_array([invited_developer.id])
        expect(billed_user_ids[:shared_project_user_ids]).to match_array([invited_developer.id])
      end

      context 'when excluding guests' do
        subject(:billed_user_ids) do
          described_class.new(group, exclude_guests: true, user_ids: listed_user_ids).execute
        end

        it 'includes only the listed billed users that are not guests' do
          expect(billed_user_ids[:user_ids]).to match_array([project_developer.id, invited_developer.id])
        end
      end

      context 'when all listed users are group members' do
        let(:listed_user_ids) { [group_guest.id, group_developer.id] }

        it 'does not query the other scopes', :aggregate_failures do
          expect(group).not_to receive(:billed_project_users)
          expect(group).not_to receive(:billed_shared_group_users)
          expect(group).not_to receive(:billed_invited_group_to_project_users)

          expect(billed_user_ids[:user_ids]).to match_array(listed_user_ids)
        end
      end

      context 'when the last listed user is a project member' do
        let(:listed_user_ids) { [group_guest.id, project_developer.id] }

        it 'does not query the shared scopes', :aggregate_failures do
          expect(group).not_to receive(:billed_shared_group_users)
          expect(group).not_to receive(:billed_invited_group_to_project_users)

          expect(billed_user_ids[:user_ids]).to match_array(listed_user_ids)
        end
      end

      context 'when the list is empty' do
        let(:listed_user_ids) { [] }

        it 'returns no users' do
          expect(billed_user_ids.values).to all(be_empty)
        end
      end
    end
  end
end
