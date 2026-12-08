# frozen_string_literal: true

require 'spec_helper'

RSpec.describe NotificationService, :mailer, feature_category: :team_planning do
  include EmailSpec::Matchers
  include NotificationHelpers

  include_context 'with notification service setup'

  shared_examples 'participating by confidential note notification' do
    context 'when user is mentioned on confidential note' do
      let_it_be(:guest_1) { create(:user) }
      let_it_be(:guest_2) { create(:user) }
      let_it_be(:reporter) { create(:user) }

      before do
        issuable.resource_parent.add_guest(guest_1)
        issuable.resource_parent.add_guest(guest_2)
        issuable.resource_parent.add_reporter(reporter)
      end

      it 'only emails authorized users' do
        confidential_note_text = "#{guest_1.to_reference} and #{guest_2.to_reference} and #{reporter.to_reference}"
        note_text = "Mentions #{guest_2.to_reference}"
        create(:note_on_issue, noteable: issuable, project_id: project.id, note: confidential_note_text, confidential: true)
        create(:note_on_issue, noteable: issuable, project_id: project.id, note: note_text)

        expect do
          notification_trigger
        end.to enqueue_mail_with(Notify, mailer_method, guest_2, any_args)
          .and(enqueue_mail_with(Notify, mailer_method, reporter, any_args))
          .and(not_enqueue_mail_with(Notify, mailer_method, guest_1, any_args))
      end
    end
  end

  describe 'Issues and Work Items', :aggregate_failures do
    let(:another_project) { create(:project, :public, namespace: group) }
    let(:issue) { create(:issue, project: project, assignees: [assignee], description: 'cc @participant @unsubscribed_mentioned') }

    let_it_be(:group) { create(:group) }
    let_it_be_with_reload(:project) { create(:project, :public, namespace: group) }

    before_all do
      build_team(project)
      move_to_child_group(project)
      add_users(project)
    end

    before do
      project.reload
      add_user_subscriptions(issue)
      reset_delivered_emails!
      update_custom_notification(:new_issue, u_guest_custom, resource: project)
      update_custom_notification(:new_issue, u_custom_global)

      issue.author.notified_of_own_activity = false
    end

    describe '#new_issue' do
      it 'notifies the expected users' do
        expect do
          notification.new_issue(issue, u_disabled)
        end.to enqueue_mail_with(Notify, :new_issue_email, assignee, issue, 'assigned')
          .and(enqueue_mail_with(Notify, :new_issue_email, u_watcher, issue, nil))
          .and(enqueue_mail_with(Notify, :new_issue_email, u_guest_watcher, issue, nil))
          .and(enqueue_mail_with(Notify, :new_issue_email, u_guest_custom, issue, nil))
          .and(enqueue_mail_with(Notify, :new_issue_email, u_custom_global, issue, nil))
          .and(enqueue_mail_with(Notify, :new_issue_email, u_participant_mentioned, issue, 'mentioned'))
          .and(enqueue_mail_with(Notify, :new_issue_email, g_global_watcher.id, issue.id, nil))
          .and(enqueue_mail_with(Notify, :new_issue_email, g_watcher, issue, nil))
          .and(enqueue_mail_with(Notify, :new_issue_email, unsubscribed_mentioned, issue, 'mentioned'))
          .and(enqueue_mail_with(Notify, :new_issue_email, pg_watcher, issue, nil))
          .and(not_enqueue_mail_with(Notify, :new_issue_email, u_mentioned, any_args))
          .and(not_enqueue_mail_with(Notify, :new_issue_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :new_issue_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :new_issue_email, u_lazy_participant, any_args))
          .and(not_enqueue_mail_with(Notify, :new_issue_email, pg_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :new_issue_email, pg_mention, any_args))
      end

      context 'when user has an only mention notification setting' do
        before do
          create_global_setting_for(issue.assignees.first, :mention)
        end

        it 'does not send assignee notifications' do
          expect do
            notification.new_issue(issue, u_disabled)
          end.to not_enqueue_mail_with(Notify, :new_issue_email, issue.assignees.first, any_args)
        end
      end

      it 'properly prioritizes notification reason' do
        # have assignee be both assigned and mentioned
        issue.update_attribute(:description, "/cc #{assignee.to_reference} #{u_mentioned.to_reference}")

        expect do
          notification.new_issue(issue, u_disabled)
        end.to enqueue_mail_with(Notify, :new_issue_email, assignee, issue, 'assigned')
          .and(enqueue_mail_with(Notify, :new_issue_email, u_mentioned, issue, 'mentioned'))
      end

      it 'adds "assigned" reason for assignees if any' do
        expect do
          notification.new_issue(issue, u_disabled)
        end.to enqueue_mail_with(Notify, :new_issue_email, assignee, issue, 'assigned')
      end

      it "emails any mentioned users with the mention level" do
        issue.description = u_mentioned.to_reference

        expect do
          notification.new_issue(issue, u_disabled)
        end.to enqueue_mail_with(Notify, :new_issue_email, u_mentioned, issue, 'mentioned')
      end

      it "emails the author if they've opted into notifications about their activity" do
        issue.author.notified_of_own_activity = true

        expect do
          notification.new_issue(issue, issue.author)
        end.to enqueue_mail_with(Notify, :new_issue_email, issue.author, issue, 'own_activity')
      end

      it "doesn't email the author if they haven't opted into notifications about their activity" do
        expect do
          notification.new_issue(issue, issue.author)
        end.to not_enqueue_mail_with(Notify, :new_issue_email, issue.author, any_args)
      end

      it "emails subscribers of the issue's labels and adds `subscribed` reason" do
        user_1 = create(:user)
        user_2 = create(:user)
        user_3 = create(:user)
        user_4 = create(:user)
        label = create(:label, project: project, issues: [issue])
        group_label = create(:group_label, group: group, issues: [issue])
        issue.reload
        label.toggle_subscription(user_1, project)
        group_label.toggle_subscription(user_2, project)
        group_label.toggle_subscription(user_3, another_project)
        group_label.toggle_subscription(user_4)

        expect do
          notification.new_issue(issue, issue.author)
        end.to enqueue_mail_with(Notify, :new_issue_email, user_1, issue, NotificationReason::SUBSCRIBED)
          .and(enqueue_mail_with(Notify, :new_issue_email, user_2, issue, NotificationReason::SUBSCRIBED))
          .and(enqueue_mail_with(Notify, :new_issue_email, user_4, issue, NotificationReason::SUBSCRIBED))
          .and(not_enqueue_mail_with(Notify, :new_issue_email, user_3, any_args))
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { issue }
        let(:notification_trigger) { notification.new_issue(issue, u_disabled) }
      end

      context 'confidential issues' do
        let(:author) { create(:user) }
        let(:non_member) { create(:user) }
        let(:member) { create(:user) }
        let(:guest) { create(:user) }
        let(:admin) { create(:admin) }
        let(:confidential_issue) { create(:issue, :confidential, project: project, title: 'Confidential issue', author: author, assignees: [assignee]) }

        it "emails subscribers of the issue's labels that can read the issue" do
          project.add_developer(member)
          project.add_guest(guest)

          label = create(:label, project: project, issues: [confidential_issue])
          confidential_issue.reload
          label.toggle_subscription(non_member, project)
          label.toggle_subscription(author, project)
          label.toggle_subscription(assignee, project)
          label.toggle_subscription(member, project)
          label.toggle_subscription(guest, project)
          label.toggle_subscription(admin, project)

          expect do
            notification.new_issue(confidential_issue, issue.author)
          end.to enqueue_mail_with(Notify, :new_issue_email, assignee, confidential_issue, NotificationReason::ASSIGNED)
            .and(enqueue_mail_with(Notify, :new_issue_email, member, confidential_issue, NotificationReason::SUBSCRIBED))
            .and(enqueue_mail_with(Notify, :new_issue_email, admin, confidential_issue, NotificationReason::SUBSCRIBED))
            .and(not_enqueue_mail_with(Notify, :new_issue_email, u_guest_watcher, any_args))
            .and(not_enqueue_mail_with(Notify, :new_issue_email, non_member, any_args))
            .and(not_enqueue_mail_with(Notify, :new_issue_email, author, any_args))
            .and(not_enqueue_mail_with(Notify, :new_issue_email, guest, any_args))
        end
      end

      context 'when the author is not allowed to trigger notifications' do
        let(:object) { issue }
        let(:action) { notification.new_issue(issue, current_user) }
        let(:notification_method) { :new_issue_email }

        context 'because they are blocked' do
          let(:current_user) { blocked_user }

          include_examples 'is not able to send notifications', check_delivery_jobs_queue: true
        end

        context 'because they are a ghost' do
          let(:current_user) { ghost_user }

          include_examples 'is not able to send notifications', check_delivery_jobs_queue: true
        end
      end

      context 'with work item' do
        shared_examples 'notifies user with custom notification settings' do
          it 'notifies user with custom notification settings' do
            expect do
              notification.new_issue(item, u_guest_custom)
            end.to enqueue_mail_with(Notify, :new_issue_email, u_guest_custom, item, nil)
          end
        end

        context 'of type task' do
          let(:item) { create(:work_item, :task, project: project) }

          include_examples 'notifies user with custom notification settings'
        end

        context 'of type ticket' do
          let(:item) { create(:work_item, :ticket, project: project) }

          include_examples 'notifies user with custom notification settings'
        end
      end
    end

    describe '#new_mentions_in_issue' do
      let(:notification_method) { :new_mentions_in_issue }
      let(:mentionable) { issue }
      let(:object) { mentionable }
      let(:action) { send_notifications(u_mentioned, current_user: current_user) }

      it 'sends no emails when no new mentions are present' do
        send_notifications

        expect_no_delivery_jobs
      end

      it 'emails new mentions with a watch level higher than mention' do
        expect do
          send_notifications(u_watcher, u_participant_mentioned, u_custom_global, u_mentioned)
        end.to have_only_enqueued_mail_with_args(
          Notify,
          :new_mention_in_issue_email,
          [u_watcher.id, mentionable.id, any_args],
          [u_participant_mentioned.id, mentionable.id, any_args],
          [u_custom_global.id, mentionable.id, any_args],
          [u_mentioned.id, mentionable.id, any_args]
        )
      end

      it 'does not email new mentions with a watch level equal to or less than mention' do
        send_notifications(u_disabled)

        expect_no_delivery_jobs
      end

      it 'emails new mentions despite being unsubscribed' do
        expect do
          send_notifications(unsubscribed_mentioned)
        end.to have_only_enqueued_mail_with_args(
          Notify,
          :new_mention_in_issue_email,
          [unsubscribed_mentioned.id, mentionable.id, any_args]
        )
      end

      it 'sends the proper notification reason header' do
        expect do
          send_notifications(u_watcher)
        end.to have_only_enqueued_mail_with_args(
          Notify,
          :new_mention_in_issue_email,
          [u_watcher.id, mentionable.id, anything, NotificationReason::MENTIONED]
        )
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { issue }
        let(:notification_trigger) { send_notifications(u_watcher, u_participant_mentioned, u_custom_global, u_mentioned) }
      end

      context 'where current_user is blocked' do
        let(:current_user) { blocked_user }

        include_examples 'is not able to send notifications', check_delivery_jobs_queue: true
      end

      context 'where current_user is a ghost' do
        let(:current_user) { ghost_user }

        include_examples 'is not able to send notifications', check_delivery_jobs_queue: true
      end
    end

    describe '#reassigned_issue' do
      let(:mailer_method) { :reassigned_issue_email }

      before do
        update_custom_notification(:reassign_issue, u_guest_custom, resource: project)
        update_custom_notification(:reassign_issue, u_custom_global)
      end

      it 'emails new assignee' do
        expect do
          notification.reassigned_issue(issue, u_disabled, [assignee])
        end.to enqueue_mail_with(Notify, :reassigned_issue_email, issue.assignees.first, any_args)
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_guest_watcher, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_guest_custom, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_custom_global, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_participant_mentioned, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, subscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_issue_email, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_issue_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_issue_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_issue_email, u_lazy_participant, any_args))
      end

      it 'adds "assigned" reason for new assignee' do
        expect do
          notification.reassigned_issue(issue, u_disabled, [assignee])
        end.to enqueue_mail_with(
          Notify,
          :reassigned_issue_email,
          issue.assignees.first,
          anything,
          anything,
          anything,
          NotificationReason::ASSIGNED
        )
      end

      it 'emails previous assignee even if they have the "on mention" notif level' do
        issue.assignees = [u_mentioned]

        expect do
          notification.reassigned_issue(issue, u_disabled, [u_watcher])
        end.to enqueue_mail_with(Notify, :reassigned_issue_email, u_mentioned, any_args)
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_guest_watcher, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_guest_custom, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_participant_mentioned, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, subscriber, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_custom_global, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_issue_email, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_issue_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_issue_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_issue_email, u_lazy_participant, any_args))
      end

      it 'emails new assignee even if they have the "on mention" notif level' do
        issue.assignees = [u_mentioned]

        expect(issue.assignees.first).to eq(u_mentioned)
        expect do
          notification.reassigned_issue(issue, u_disabled, [u_mentioned])
        end.to enqueue_mail_with(Notify, :reassigned_issue_email, issue.assignees.first, any_args)
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_guest_watcher, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_guest_custom, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_participant_mentioned, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, subscriber, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_custom_global, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_issue_email, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_issue_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_issue_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_issue_email, u_lazy_participant, any_args))
      end

      it 'does not email new assignee if they are the current user' do
        issue.assignees = [u_mentioned]
        notification.reassigned_issue(issue, u_mentioned, [u_mentioned])

        expect(issue.assignees.first).to eq(u_mentioned)
        expect do
          notification.reassigned_issue(issue, u_mentioned, [u_mentioned])
        end.to enqueue_mail_with(Notify, :reassigned_issue_email, u_watcher, any_args)
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_guest_watcher, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_guest_custom, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_participant_mentioned, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, subscriber, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_issue_email, u_custom_global, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_issue_email, issue.assignees.first, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_issue_email, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_issue_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_issue_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_issue_email, u_lazy_participant, any_args))
      end

      it_behaves_like 'participating notifications' do
        let(:participant) { create(:user, username: 'user-participant') }
        let(:issuable) { issue }
        let(:notification_trigger) { notification.reassigned_issue(issue, u_disabled, [assignee]) }
      end

      it_behaves_like 'participating by confidential note notification' do
        let(:issuable) { issue }
        let(:notification_trigger) { notification.reassigned_issue(issue, u_disabled, [assignee]) }
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { issue }
        let(:notification_trigger) { notification.reassigned_issue(issue, u_disabled, [assignee]) }
      end
    end

    describe '#relabeled_issue' do
      let(:group_label_1) { create(:group_label, group: group, title: 'Group Label 1', issues: [issue]) }
      let(:group_label_2) { create(:group_label, group: group, title: 'Group Label 2') }
      let(:label_1) { create(:label, project: project, title: 'Label 1', issues: [issue]) }
      let(:label_2) { create(:label, project: project, title: 'Label 2') }
      let!(:subscriber_to_group_label_1) { create(:user) { |u| group_label_1.toggle_subscription(u, project) } }
      let!(:subscriber_1_to_group_label_2) { create(:user) { |u| group_label_2.toggle_subscription(u, project) } }
      let!(:subscriber_2_to_group_label_2) { create(:user) { |u| group_label_2.toggle_subscription(u) } }
      let!(:subscriber_to_group_label_2_on_another_project) { create(:user) { |u| group_label_2.toggle_subscription(u, another_project) } }
      let!(:subscriber_to_label_1) { create(:user) { |u| label_1.toggle_subscription(u, project) } }
      let!(:subscriber_to_label_2) { create(:user) { |u| label_2.toggle_subscription(u, project) } }

      it "emails the current user if they've opted into notifications about their activity" do
        subscriber_to_label_2.notified_of_own_activity = true

        expect do
          notification.relabeled_issue(issue, [group_label_2, label_2], subscriber_to_label_2)
        end.to enqueue_mail_with(Notify, :relabeled_issue_email, subscriber_to_label_2, any_args)
      end

      it "doesn't email the current user if they haven't opted into notifications about their activity" do
        expect do
          notification.relabeled_issue(issue, [group_label_2, label_2], subscriber_to_label_2)
        end.to not_enqueue_mail_with(Notify, :relabeled_issue_email, subscriber_to_label_2, any_args)
      end

      it "doesn't send email to anyone but subscribers of the given labels" do
        expect do
          notification.relabeled_issue(issue, [group_label_2, label_2], u_disabled)
        end.to enqueue_mail_with(Notify, :relabeled_issue_email, subscriber_1_to_group_label_2, any_args)
          .and(enqueue_mail_with(Notify, :relabeled_issue_email, subscriber_2_to_group_label_2, any_args))
          .and(enqueue_mail_with(Notify, :relabeled_issue_email, subscriber_to_label_2, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_issue_email, subscriber_to_label_1, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_issue_email, subscriber_to_group_label_1, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_issue_email, subscriber_to_group_label_2_on_another_project, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_issue_email, issue.assignees.first, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_issue_email, issue.author, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_issue_email, u_watcher, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_issue_email, u_guest_watcher, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_issue_email, u_participant_mentioned, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_issue_email, subscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_issue_email, watcher_and_subscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_issue_email, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_issue_email, u_participating, any_args))
      end

      it "doesn't send multiple email when a user is subscribed to multiple given labels" do
        subscriber_to_both = create(:user) do |user|
          [label_1, label_2].each { |label| label.toggle_subscription(user, project) }
        end

        expect do
          notification.relabeled_issue(issue, [label_1, label_2], u_disabled)
        end.to enqueue_mail_with(Notify, :relabeled_issue_email, subscriber_to_label_1, any_args)
          .and(enqueue_mail_with(Notify, :relabeled_issue_email, subscriber_to_label_2, any_args))
          .and(enqueue_mail_with(Notify, :relabeled_issue_email, subscriber_to_both, any_args))
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { issue }
        let(:notification_trigger) { notification.relabeled_issue(issue, [group_label_2, label_2], u_disabled) }
      end

      context 'confidential issues' do
        let(:author) { create(:user) }
        let(:non_member) { create(:user) }
        let(:member) { create(:user) }
        let(:guest) { create(:user) }
        let(:admin) { create(:admin) }
        let(:confidential_issue) { create(:issue, :confidential, project: project, title: 'Confidential issue', author: author, assignees: [assignee]) }
        let!(:label_1) { create(:label, project: project, issues: [confidential_issue]) }
        let!(:label_2) { create(:label, project: project) }

        it "emails subscribers of the issue's labels that can read the issue" do
          project.add_developer(member)
          project.add_guest(guest)

          label_2.toggle_subscription(non_member, project)
          label_2.toggle_subscription(author, project)
          label_2.toggle_subscription(assignee, project)
          label_2.toggle_subscription(member, project)
          label_2.toggle_subscription(guest, project)
          label_2.toggle_subscription(admin, project)

          reset_delivered_emails!

          expect do
            notification.relabeled_issue(confidential_issue, [label_2], u_disabled)
          end.to enqueue_mail_with(Notify, :relabeled_issue_email, author, any_args)
            .and(enqueue_mail_with(Notify, :relabeled_issue_email, assignee, any_args))
            .and(enqueue_mail_with(Notify, :relabeled_issue_email, member, any_args))
            .and(enqueue_mail_with(Notify, :relabeled_issue_email, admin, any_args))
            .and(not_enqueue_mail_with(Notify, :relabeled_issue_email, non_member, any_args))
            .and(not_enqueue_mail_with(Notify, :relabeled_issue_email, guest, any_args))
        end
      end
    end

    describe '#removed_milestone on Issue' do
      let(:mailer_method) { :removed_milestone_issue_email }

      context 'when the issue is removed from a milestone' do
        let(:milestone) { create(:milestone, project: project, issues: [issue]) }
        let!(:subscriber_to_new_milestone) { create(:user) { |u| issue.toggle_subscription(u, project) } }

        it_behaves_like 'altered milestone notification' do
          let(:notification_target)  { issue }
          let(:notification_trigger) { notification.removed_milestone(issue, issue.author) }
        end

        it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
          let(:notification_target)  { issue }
          let(:notification_trigger) { notification.removed_milestone(issue, issue.author) }
        end

        it_behaves_like 'participating by confidential note notification' do
          let(:issuable) { issue }
          let(:notification_trigger) { notification.removed_milestone(issue, issue.author) }
        end
      end

      context 'confidential issues' do
        let(:author) { create(:user) }
        let(:non_member) { create(:user) }
        let(:member) { create(:user) }
        let(:guest) { create(:user) }
        let(:admin) { create(:admin) }
        let(:confidential_issue) { create(:issue, :confidential, project: project, title: 'Confidential issue', author: author, assignees: [assignee]) }
        let(:milestone) { create(:milestone, project: project, issues: [confidential_issue]) }

        it "emails subscribers of the issue's milestone that can read the issue" do
          project.add_developer(member)
          project.add_guest(guest)

          confidential_issue.subscribe(non_member, project)
          confidential_issue.subscribe(author, project)
          confidential_issue.subscribe(assignee, project)
          confidential_issue.subscribe(member, project)
          confidential_issue.subscribe(guest, project)
          confidential_issue.subscribe(admin, project)

          reset_delivered_emails!

          expect do
            notification.removed_milestone(confidential_issue, u_disabled)
          end.to enqueue_mail_with(Notify, :removed_milestone_issue_email, author, any_args)
            .and(enqueue_mail_with(Notify, :removed_milestone_issue_email, assignee, any_args))
            .and(enqueue_mail_with(Notify, :removed_milestone_issue_email, member, any_args))
            .and(enqueue_mail_with(Notify, :removed_milestone_issue_email, admin, any_args))
            .and(not_enqueue_mail_with(Notify, :removed_milestone_issue_email, non_member, any_args))
            .and(not_enqueue_mail_with(Notify, :removed_milestone_issue_email, guest, any_args))
        end
      end
    end

    describe '#changed_milestone on Issue' do
      let(:mailer_method) { :changed_milestone_issue_email }

      context 'when the issue is moved to a new milestone' do
        let(:new_milestone) { create(:milestone, project: project, issues: [issue]) }
        let!(:subscriber_to_new_milestone) { create(:user) { |u| issue.toggle_subscription(u, project) } }

        it_behaves_like 'altered milestone notification' do
          let(:notification_target)  { issue }
          let(:notification_trigger) { notification.changed_milestone(issue, new_milestone, issue.author) }
        end

        it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
          let(:notification_target)  { issue }
          let(:notification_trigger) { notification.changed_milestone(issue, new_milestone, issue.author) }
        end
      end

      context 'confidential issues' do
        let(:author) { create(:user) }
        let(:non_member) { create(:user) }
        let(:member) { create(:user) }
        let(:guest) { create(:user) }
        let(:admin) { create(:admin) }
        let(:confidential_issue) { create(:issue, :confidential, project: project, title: 'Confidential issue', author: author, assignees: [assignee]) }
        let(:new_milestone) { create(:milestone, project: project, issues: [confidential_issue]) }

        it "emails subscribers of the issue's milestone that can read the issue" do
          project.add_developer(member)
          project.add_guest(guest)

          confidential_issue.subscribe(non_member, project)
          confidential_issue.subscribe(author, project)
          confidential_issue.subscribe(assignee, project)
          confidential_issue.subscribe(member, project)
          confidential_issue.subscribe(guest, project)
          confidential_issue.subscribe(admin, project)

          reset_delivered_emails!

          expect do
            notification.changed_milestone(confidential_issue, new_milestone, u_disabled)
          end.to enqueue_mail_with(Notify, :changed_milestone_issue_email, author, any_args)
            .and(enqueue_mail_with(Notify, :changed_milestone_issue_email, assignee, any_args))
            .and(enqueue_mail_with(Notify, :changed_milestone_issue_email, member, any_args))
            .and(enqueue_mail_with(Notify, :changed_milestone_issue_email, admin, any_args))
            .and(not_enqueue_mail_with(Notify, :changed_milestone_issue_email, non_member, any_args))
            .and(not_enqueue_mail_with(Notify, :changed_milestone_issue_email, guest, any_args))
        end
      end
    end

    describe '#close_issue' do
      let(:mailer_method) { :closed_issue_email }

      before do
        update_custom_notification(:close_issue, u_guest_custom, resource: project)
        update_custom_notification(:close_issue, u_custom_global)
      end

      it 'sends email to issue assignee and issue author' do
        expect do
          notification.close_issue(issue, u_disabled)
        end.to enqueue_mail_with(Notify, :closed_issue_email, issue.assignees.first, any_args)
          .and(enqueue_mail_with(Notify, :closed_issue_email, issue.author, any_args))
          .and(enqueue_mail_with(Notify, :closed_issue_email, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, :closed_issue_email, u_guest_watcher, any_args))
          .and(enqueue_mail_with(Notify, :closed_issue_email, u_guest_custom, any_args))
          .and(enqueue_mail_with(Notify, :closed_issue_email, u_custom_global, any_args))
          .and(enqueue_mail_with(Notify, :closed_issue_email, u_participant_mentioned, any_args))
          .and(enqueue_mail_with(Notify, :closed_issue_email, subscriber, any_args))
          .and(enqueue_mail_with(Notify, :closed_issue_email, watcher_and_subscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :closed_issue_email, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :closed_issue_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :closed_issue_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :closed_issue_email, u_lazy_participant, any_args))
      end

      it_behaves_like 'participating notifications' do
        let(:participant) { create(:user, username: 'user-participant') }
        let(:issuable) { issue }
        let(:notification_trigger) { notification.close_issue(issue, u_disabled) }
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { issue }
        let(:notification_trigger) { notification.close_issue(issue, u_disabled) }
      end

      it_behaves_like 'participating by confidential note notification' do
        let(:issuable) { issue }
        let(:notification_trigger) { notification.close_issue(issue, u_disabled) }
      end

      it 'adds "subscribed" reason to subscriber emails', :deliver_mails_inline do
        user_1 = create(:user)
        issue.subscribe(user_1)
        issue.reload

        notification.close_issue(issue, u_disabled)

        email = find_email_for(user_1)
        expect(email).to have_header('X-GitLab-NotificationReason', NotificationReason::SUBSCRIBED)
      end
    end

    describe '#reopen_issue' do
      let(:mailer_method) { :issue_status_changed_email }

      before do
        update_custom_notification(:reopen_issue, u_guest_custom, resource: project)
        update_custom_notification(:reopen_issue, u_custom_global)
      end

      it 'sends email to issue notification recipients' do
        expect do
          notification.reopen_issue(issue, u_disabled)
        end.to enqueue_mail_with(Notify, :issue_status_changed_email, issue.assignees.first, any_args)
          .and(enqueue_mail_with(Notify, :issue_status_changed_email, issue.author, any_args))
          .and(enqueue_mail_with(Notify, :issue_status_changed_email, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, :issue_status_changed_email, u_guest_watcher, any_args))
          .and(enqueue_mail_with(Notify, :issue_status_changed_email, u_guest_custom, any_args))
          .and(enqueue_mail_with(Notify, :issue_status_changed_email, u_custom_global, any_args))
          .and(enqueue_mail_with(Notify, :issue_status_changed_email, u_participant_mentioned, any_args))
          .and(enqueue_mail_with(Notify, :issue_status_changed_email, subscriber, any_args))
          .and(enqueue_mail_with(Notify, :issue_status_changed_email, watcher_and_subscriber, any_args))
      end

      it_behaves_like 'participating notifications' do
        let(:participant) { create(:user, username: 'user-participant') }
        let(:issuable) { issue }
        let(:notification_trigger) { notification.reopen_issue(issue, u_disabled) }
      end

      it_behaves_like 'participating by confidential note notification' do
        let(:issuable) { issue }
        let(:notification_trigger) { notification.reopen_issue(issue, u_disabled) }
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { issue }
        let(:notification_trigger) { notification.reopen_issue(issue, u_disabled) }
      end
    end

    describe '#issue_moved' do
      let_it_be(:new_issue) { create(:issue) }

      let(:mailer_method) { :issue_moved_email }

      it 'sends email to issue notification recipients' do
        expect do
          notification.issue_moved(issue, new_issue, u_disabled)
        end.to enqueue_mail_with(Notify, mailer_method, issue.assignees.first, any_args)
          .and(enqueue_mail_with(Notify, mailer_method, issue.author, any_args))
          .and(enqueue_mail_with(Notify, mailer_method, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, mailer_method, u_guest_watcher, any_args))
          .and(enqueue_mail_with(Notify, mailer_method, u_participant_mentioned, any_args))
          .and(enqueue_mail_with(Notify, mailer_method, subscriber, any_args))
          .and(enqueue_mail_with(Notify, mailer_method, watcher_and_subscriber, any_args))
          .and(not_enqueue_mail_with(Notify, mailer_method, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, mailer_method, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, mailer_method, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, mailer_method, u_lazy_participant, any_args))
      end

      it_behaves_like 'participating notifications' do
        let(:participant) { create(:user, username: 'user-participant') }
        let(:issuable) { issue }
        let(:notification_trigger) { notification.issue_moved(issue, new_issue, u_disabled) }
      end

      it_behaves_like 'participating by confidential note notification' do
        let(:issuable) { issue }
        let(:notification_trigger) { notification.issue_moved(issue, new_issue, u_disabled) }
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { issue }
        let(:notification_trigger) { notification.issue_moved(issue, new_issue, u_disabled) }
      end
    end

    describe '#issue_cloned' do
      let_it_be(:new_issue) { create(:issue) }

      let(:mailer_method) { :issue_cloned_email }

      it 'sends email to issue notification recipients' do
        expect do
          notification.issue_cloned(issue, new_issue, u_disabled)
        end.to enqueue_mail_with(Notify, mailer_method, issue.assignees.first, any_args)
          .and(enqueue_mail_with(Notify, mailer_method, issue.author, any_args))
          .and(enqueue_mail_with(Notify, mailer_method, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, mailer_method, u_guest_watcher, any_args))
          .and(enqueue_mail_with(Notify, mailer_method, u_participant_mentioned, any_args))
          .and(enqueue_mail_with(Notify, mailer_method, subscriber, any_args))
          .and(enqueue_mail_with(Notify, mailer_method, watcher_and_subscriber, any_args))
          .and(not_enqueue_mail_with(Notify, mailer_method, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, mailer_method, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, mailer_method, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, mailer_method, u_lazy_participant, any_args))
      end

      it_behaves_like 'participating notifications' do
        let(:participant) { create(:user, username: 'user-participant') }
        let(:issuable) { issue }
        let(:notification_trigger) { notification.issue_cloned(issue, new_issue, u_disabled) }
      end

      it_behaves_like 'participating by confidential note notification' do
        let(:issuable) { issue }
        let(:notification_trigger) { notification.issue_cloned(issue, new_issue, u_disabled) }
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { issue }
        let(:notification_trigger) { notification.issue_cloned(issue, new_issue, u_disabled) }
      end
    end

    describe '#issue_due' do
      let(:mailer_method) { :issue_due_email }

      before do
        issue.update!(due_date: Date.today)

        update_custom_notification(:issue_due, u_guest_custom, resource: project)
        update_custom_notification(:issue_due, u_custom_global)
      end

      it 'sends email to issue notification recipients, excluding watchers' do
        expect do
          notification.issue_due(issue)
        end.to enqueue_mail_with(Notify, :issue_due_email, issue.assignees.first, any_args)
          .and(enqueue_mail_with(Notify, :issue_due_email, issue.author, any_args))
          .and(enqueue_mail_with(Notify, :issue_due_email, u_guest_custom, any_args))
          .and(enqueue_mail_with(Notify, :issue_due_email, u_custom_global, any_args))
          .and(enqueue_mail_with(Notify, :issue_due_email, u_participant_mentioned, any_args))
          .and(enqueue_mail_with(Notify, :issue_due_email, subscriber, any_args))
          .and(enqueue_mail_with(Notify, :issue_due_email, watcher_and_subscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :issue_due_email, u_watcher, any_args))
          .and(not_enqueue_mail_with(Notify, :issue_due_email, u_guest_watcher, any_args))
          .and(not_enqueue_mail_with(Notify, :issue_due_email, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :issue_due_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :issue_due_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :issue_due_email, u_lazy_participant, any_args))
      end

      it 'sends the email from the author', :deliver_mails_inline do
        notification.issue_due(issue)
        email = find_email_for(subscriber)

        expect(email.header[:from].display_names).to eq(["#{issue.author.name} (@#{issue.author.username})"])
      end

      it_behaves_like 'participating notifications' do
        let(:participant) { create(:user, username: 'user-participant') }
        let(:issuable) { issue }
        let(:notification_trigger) { notification.issue_due(issue) }
      end

      it_behaves_like 'participating by confidential note notification' do
        let(:issuable) { issue }
        let(:notification_trigger) { notification.issue_due(issue) }
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { issue }
        let(:notification_trigger) { notification.issue_due(issue) }
      end
    end
  end
end
