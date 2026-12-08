# frozen_string_literal: true

require 'spec_helper'

RSpec.describe NotificationRecipients::Builder::NewNote, feature_category: :team_planning do
  describe '#notification_recipients' do
    let_it_be(:group, freeze: false) { create(:group, :public) }
    let_it_be(:epic, freeze: false) { create(:epic, group: group) }
    let_it_be(:epic_work_item_as_issue, freeze: false) { Issue.find(epic.issue_id) }

    let_it_be(:participant, freeze: false) { create(:user) }
    let_it_be(:non_member_participant, freeze: false) { create(:user) }
    let_it_be(:group_watcher, freeze: false) { create(:user) }
    let_it_be(:guest_group_watcher, freeze: false) { create(:user) }
    let_it_be(:subscriber, freeze: false) { create(:user) }
    let_it_be(:unsubscribed_user, freeze: false) { create(:user) }
    let_it_be(:non_member_subscriber, freeze: false) { create(:user) }

    let_it_be(:notification_setting_guest_w, freeze: false) do
      create(:notification_setting, source: group, user: guest_group_watcher, level: 2)
    end

    let_it_be(:notification_setting_group_w, freeze: false) do
      create(:notification_setting, source: group, user: group_watcher, level: 2)
    end

    let_it_be(:subscriptions, freeze: false) do
      [
        create(:subscription, project: nil, user: subscriber, subscribable: epic, subscribed: true),
        create(:subscription, project: nil, user: unsubscribed_user, subscribable: epic, subscribed: false),
        create(:subscription, project: nil, user: non_member_subscriber, subscribable: epic, subscribed: true)
      ]
    end

    subject(:notification_recipients_builder) { described_class.new(note) }

    before_all do
      group.add_developer(participant)
      group.add_guest(guest_group_watcher)
      group.add_developer(subscriber)
      group.add_developer(group_watcher)
    end

    before do
      stub_licensed_features(epics: true)

      allow(epic).to receive(:participants).and_return([participant, non_member_participant])
      allow(epic_work_item_as_issue).to receive(:participants).and_return([participant, non_member_participant])
    end

    context 'for legacy epic' do
      context 'for public notes' do
        let_it_be(:note, freeze: false) { create(:note_on_epic, noteable: epic) }

        it 'adds all participants, watchers and subscribers' do
          expect(notification_recipients_builder.notification_recipients.map(&:user)).to contain_exactly(
            participant, non_member_participant, group_watcher, guest_group_watcher, subscriber, non_member_subscriber
          )
        end
      end

      context 'for confidential notes' do
        let_it_be(:note, freeze: false) { create(:note_on_epic, :confidential, noteable: epic) }

        it 'adds all participants, watchers and subscribers that are group members' do
          expect(notification_recipients_builder.notification_recipients.map(&:user)).to contain_exactly(
            participant, group_watcher, subscriber
          )
        end
      end
    end

    context 'for epic work item' do
      context 'for public notes' do
        let_it_be(:note, freeze: false) { create(:note_on_epic, noteable: epic_work_item_as_issue) }

        it 'adds all participants, watchers and subscribers' do
          expect(notification_recipients_builder.notification_recipients.map(&:user)).to contain_exactly(
            participant, non_member_participant, group_watcher, guest_group_watcher, subscriber, non_member_subscriber
          )
        end
      end

      context 'for confidential notes' do
        let_it_be(:note, freeze: false) { create(:note_on_epic, :confidential, noteable: epic_work_item_as_issue) }

        it 'adds all participants, watchers and subscribers that are group members' do
          expect(notification_recipients_builder.notification_recipients.map(&:user)).to contain_exactly(
            participant, group_watcher, subscriber
          )
        end
      end
    end

    context 'for a note stored under a participant' do
      let_it_be(:author) { create(:user) }
      let_it_be(:project) { create(:project, :public) }
      let_it_be(:issue) { create(:issue, project: project, author: author) }

      context 'when the participant posted the note' do
        let_it_be(:note) { create(:note, noteable: issue, project: project, author: author) }

        it 'does not notify the participant' do
          expect(notification_recipients_builder.notification_recipients.map(&:user)).not_to include(author)
        end
      end

      context 'when an agent session the participant started posted the note' do
        let_it_be(:note) { create(:note, noteable: issue, project: project, author: author) }

        before_all do
          workflow = create(:duo_workflows_workflow,
            project: project, user: author, service_account: create(:service_account))
          create(:duo_workflows_workflow_note, workflow: workflow, note: note)
        end

        it 'notifies the participant' do
          expect(notification_recipients_builder.notification_recipients.map(&:user)).to include(author)
        end
      end

      context 'when a session without a service account posted the note' do
        let_it_be(:note) { create(:note, noteable: issue, project: project, author: author) }

        before_all do
          workflow = create(:duo_workflows_workflow, :duo_cli, project: project, user: author)
          create(:duo_workflows_workflow_note, workflow: workflow, note: note)
        end

        it 'does not notify the participant' do
          expect(notification_recipients_builder.notification_recipients.map(&:user)).not_to include(author)
        end
      end
    end
  end
end
