# frozen_string_literal: true

require 'spec_helper'

RSpec.describe NotificationService, :mailer, feature_category: :team_planning do
  include EmailSpec::Matchers
  include NotificationHelpers

  include_context 'with notification service setup'

  shared_examples 'notifications for new mentions' do
    it 'sends no emails when no new mentions are present' do
      send_notifications
      should_not_email_anyone
    end

    it 'emails new mentions with a watch level higher than mention' do
      send_notifications(u_watcher, u_participant_mentioned, u_custom_global, u_mentioned)
      should_only_email(u_watcher, u_participant_mentioned, u_custom_global, u_mentioned)
    end

    it 'does not email new mentions with a watch level equal to or less than mention' do
      send_notifications(u_disabled)
      should_not_email_anyone
    end

    it 'emails new mentions despite being unsubscribed' do
      send_notifications(unsubscribed_mentioned)

      should_only_email(unsubscribed_mentioned)
    end

    it 'sends the proper notification reason header' do
      send_notifications(u_watcher)
      should_only_email(u_watcher)
      email = find_email_for(u_watcher)

      expect(email).to have_header('X-GitLab-NotificationReason', NotificationReason::MENTIONED)
    end
  end

  shared_examples 'participating by reviewer notification' do
    it 'emails the participant' do
      issuable.reviewers << participant

      expect do
        notification_trigger
      end.to enqueue_mail_with(Notify, mailer_method, participant, any_args)
    end
  end

  describe 'Merge Requests' do
    let(:another_project) { create(:project, :public, namespace: group) }
    let(:assignees) { Array.wrap(assignee) }
    let(:merge_request) { create :merge_request, author: author, source_project: project, assignees: assignees, description: 'cc @participant' }

    let_it_be_with_reload(:author) { create(:user) }
    let_it_be(:group) { create(:group) }
    let_it_be_with_reload(:project) { create(:project, :public, :repository, namespace: group) }

    before_all do
      build_team(project)
      add_users(project)

      project.add_maintainer(author)
      project.add_maintainer(assignee)
    end

    before do
      add_user_subscriptions(merge_request)
      update_custom_notification(:new_merge_request, u_guest_custom, resource: project)
      update_custom_notification(:new_merge_request, u_custom_global)
      reset_delivered_emails!
    end

    describe '#new_merge_request' do
      let(:mailer_method) { :new_merge_request_email }

      it 'notifies assignees, watchers and custom subscribers, but not disabled users' do
        expect do
          notification.new_merge_request(merge_request, u_disabled)
        end.to enqueue_mail_with(Notify, :new_merge_request_email, assignee, any_args)
          .and(enqueue_mail_with(Notify, :new_merge_request_email, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, :new_merge_request_email, watcher_and_subscriber, any_args))
          .and(enqueue_mail_with(Notify, :new_merge_request_email, u_participant_mentioned, any_args))
          .and(enqueue_mail_with(Notify, :new_merge_request_email, u_guest_watcher, any_args))
          .and(enqueue_mail_with(Notify, :new_merge_request_email, u_guest_custom, any_args))
          .and(enqueue_mail_with(Notify, :new_merge_request_email, u_custom_global, any_args))
          .and(not_enqueue_mail_with(Notify, :new_merge_request_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :new_merge_request_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :new_merge_request_email, u_lazy_participant, any_args))
      end

      it 'adds "assigned" reason for assignee, if any', :deliver_mails_inline do
        notification.new_merge_request(merge_request, u_disabled)

        merge_request.assignees.each do |assignee|
          email = find_email_for(assignee)

          expect(email).to have_header('X-GitLab-NotificationReason', NotificationReason::ASSIGNED)
        end
      end

      it "emails any mentioned users with the mention level" do
        merge_request.description = u_mentioned.to_reference

        expect do
          notification.new_merge_request(merge_request, u_disabled)
        end.to enqueue_mail_with(Notify, :new_merge_request_email, u_mentioned, any_args)
      end

      it "emails the author if they've opted into notifications about their activity", :deliver_mails_inline do
        merge_request.author.notified_of_own_activity = true

        notification.new_merge_request(merge_request, merge_request.author)

        should_email(merge_request.author)

        email = find_email_for(merge_request.author)
        expect(email).to have_header('X-GitLab-NotificationReason', NotificationReason::OWN_ACTIVITY)
      end

      it "doesn't email the author if they haven't opted into notifications about their activity" do
        expect do
          notification.new_merge_request(merge_request, merge_request.author)
        end.to not_enqueue_mail_with(Notify, :new_merge_request_email, merge_request.author, any_args)
      end

      it "emails subscribers of the merge request's labels" do
        user_1 = create(:user)
        user_2 = create(:user)
        user_3 = create(:user)
        user_4 = create(:user)
        label = create(:label, project: project, merge_requests: [merge_request])
        group_label = create(:group_label, group: group, merge_requests: [merge_request])
        label.toggle_subscription(user_1, project)
        group_label.toggle_subscription(user_2, project)
        group_label.toggle_subscription(user_3, another_project)
        group_label.toggle_subscription(user_4)

        expect do
          notification.new_merge_request(merge_request, u_disabled)
        end.to enqueue_mail_with(Notify, :new_merge_request_email, user_1, any_args)
          .and(enqueue_mail_with(Notify, :new_merge_request_email, user_2, any_args))
          .and(not_enqueue_mail_with(Notify, :new_merge_request_email, user_3, any_args))
          .and(enqueue_mail_with(Notify, :new_merge_request_email, user_4, any_args))
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { merge_request }
        let(:notification_trigger) { notification.new_merge_request(merge_request, u_disabled) }
      end

      describe 'Approvals' do
        let(:notification_target)  { merge_request }
        let_it_be(:maintainer) { create(:user) }

        describe '#approve_mr' do
          it 'notifies the author, subscribers, and assigned users' do
            expect do
              notification.approve_mr(merge_request, maintainer)
            end.to enqueue_mail_with(Notify, :approved_merge_request_email, assignee, any_args)
              .and(enqueue_mail_with(Notify, :approved_merge_request_email, merge_request.author, any_args))
              .and(enqueue_mail_with(Notify, :approved_merge_request_email, u_watcher, any_args))
              .and(enqueue_mail_with(Notify, :approved_merge_request_email, u_participant_mentioned, any_args))
              .and(enqueue_mail_with(Notify, :approved_merge_request_email, subscribed_participant, any_args))
              .and(enqueue_mail_with(Notify, :approved_merge_request_email, subscriber, any_args))
              .and(enqueue_mail_with(Notify, :approved_merge_request_email, watcher_and_subscriber, any_args))
              .and(enqueue_mail_with(Notify, :approved_merge_request_email, u_guest_watcher, any_args))
              .and(not_enqueue_mail_with(Notify, :approved_merge_request_email, unsubscriber, any_args))
              .and(not_enqueue_mail_with(Notify, :approved_merge_request_email, u_participating, any_args))
              .and(not_enqueue_mail_with(Notify, :approved_merge_request_email, u_disabled, any_args))
              .and(not_enqueue_mail_with(Notify, :approved_merge_request_email, u_lazy_participant, any_args))
          end

          it "emails the approver with own_activity reason if they've opted into notifications about their activity", :deliver_mails_inline do
            merge_request.author.notified_of_own_activity = true

            notification.approve_mr(merge_request, merge_request.author)

            should_email(merge_request.author)
            email = find_email_for(merge_request.author)
            expect(email).to have_header('X-GitLab-NotificationReason', NotificationReason::OWN_ACTIVITY)
          end
        end

        describe '#unapprove_mr' do
          it 'notifies the author, subscribers, and assigned users' do
            expect do
              notification.unapprove_mr(merge_request, maintainer)
            end.to enqueue_mail_with(Notify, :unapproved_merge_request_email, assignee, any_args)
              .and(enqueue_mail_with(Notify, :unapproved_merge_request_email, merge_request.author, any_args))
              .and(enqueue_mail_with(Notify, :unapproved_merge_request_email, u_watcher, any_args))
              .and(enqueue_mail_with(Notify, :unapproved_merge_request_email, u_participant_mentioned, any_args))
              .and(enqueue_mail_with(Notify, :unapproved_merge_request_email, subscribed_participant, any_args))
              .and(enqueue_mail_with(Notify, :unapproved_merge_request_email, subscriber, any_args))
              .and(enqueue_mail_with(Notify, :unapproved_merge_request_email, watcher_and_subscriber, any_args))
              .and(enqueue_mail_with(Notify, :unapproved_merge_request_email, u_guest_watcher, any_args))
              .and(not_enqueue_mail_with(Notify, :unapproved_merge_request_email, unsubscriber, any_args))
              .and(not_enqueue_mail_with(Notify, :unapproved_merge_request_email, u_participating, any_args))
              .and(not_enqueue_mail_with(Notify, :unapproved_merge_request_email, u_disabled, any_args))
              .and(not_enqueue_mail_with(Notify, :unapproved_merge_request_email, u_lazy_participant, any_args))
          end

          it "emails the unapprover with own_activity reason if they've opted into notifications about their activity", :deliver_mails_inline do
            merge_request.author.notified_of_own_activity = true

            notification.unapprove_mr(merge_request, merge_request.author)

            should_email(merge_request.author)
            email = find_email_for(merge_request.author)
            expect(email).to have_header('X-GitLab-NotificationReason', NotificationReason::OWN_ACTIVITY)
          end
        end
      end

      context 'participating' do
        it_behaves_like 'participating by assignee notification' do
          let(:participant) { create(:user, username: 'user-participant') }
          let(:issuable) { merge_request }
          let(:notification_trigger) { notification.new_merge_request(merge_request, u_disabled) }
        end

        it_behaves_like 'participating by note notification' do
          let(:participant) { create(:user, username: 'user-participant') }
          let(:issuable) { merge_request }
          let(:notification_trigger) { notification.new_merge_request(merge_request, u_disabled) }
        end

        context 'by author' do
          let(:participant) { create(:user, username: 'user-participant') }

          before do
            merge_request.author = participant
            merge_request.save!
          end

          it 'does not notify the participant who authored the merge request' do
            expect do
              notification.new_merge_request(merge_request, u_disabled)
            end.to not_enqueue_mail_with(Notify, :new_merge_request_email, participant, any_args)
          end
        end
      end

      context 'when the author is not allowed to trigger notifications' do
        let(:current_user) { nil }
        let(:notification_method) { :new_merge_request_email }
        let(:object) { merge_request }
        let(:action) { notification.new_merge_request(merge_request, current_user) }

        context 'because they are blocked' do
          let(:current_user) { blocked_user }

          it_behaves_like 'is not able to send notifications', check_delivery_jobs_queue: true
        end

        context 'because they are a ghost' do
          let(:current_user) { ghost_user }

          it_behaves_like 'is not able to send notifications', check_delivery_jobs_queue: true
        end
      end
    end

    describe '#new_mentions_in_merge_request' do
      let(:notification_method) { :new_mentions_in_merge_request }
      let(:mentionable) { merge_request }
      let(:object) { mentionable }
      let(:action) { send_notifications(u_mentioned, current_user: current_user) }

      context 'new mentions', :deliver_mails_inline do
        include_examples 'notifications for new mentions'
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { merge_request }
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

    describe '#reassigned_merge_request' do
      let(:mailer_method) { :reassigned_merge_request_email }
      let_it_be(:current_user) { create(:user) }

      before do
        update_custom_notification(:reassign_merge_request, u_guest_custom, resource: project)
        update_custom_notification(:reassign_merge_request, u_custom_global)
      end

      it 'notifies the assignee, author, watchers and subscribers, but not unsubscribers or disabled users' do
        expect do
          notification.reassigned_merge_request(merge_request, current_user, [assignee])
        end.to enqueue_mail_with(Notify, :reassigned_merge_request_email, assignee, any_args)
          .and(enqueue_mail_with(Notify, :reassigned_merge_request_email, merge_request.author, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_merge_request_email, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_merge_request_email, u_participant_mentioned, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_merge_request_email, subscriber, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_merge_request_email, watcher_and_subscriber, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_merge_request_email, u_guest_watcher, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_merge_request_email, u_guest_custom, any_args))
          .and(enqueue_mail_with(Notify, :reassigned_merge_request_email, u_custom_global, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_merge_request_email, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_merge_request_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_merge_request_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :reassigned_merge_request_email, u_lazy_participant, any_args))
      end

      it 'adds "assigned" reason for new assignee', :deliver_mails_inline do
        notification.reassigned_merge_request(merge_request, current_user, [assignee])

        merge_request.assignees.each do |assignee|
          email = find_email_for(assignee)

          expect(email).to have_header('X-GitLab-NotificationReason', NotificationReason::ASSIGNED)
        end
      end

      it_behaves_like 'participating notifications' do
        let(:participant) { create(:user, username: 'user-participant') }
        let(:issuable) { merge_request }
        let(:notification_trigger) { notification.reassigned_merge_request(merge_request, current_user, [assignee]) }
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { merge_request }
        let(:notification_trigger) { notification.reassigned_merge_request(merge_request, current_user, [assignee]) }
      end
    end

    describe '#changed_reviewer_of_merge_request' do
      let(:merge_request) { create(:merge_request, author: author, source_project: project, reviewers: [reviewer], description: 'cc @participant') }
      let(:mailer_method) { :changed_reviewer_of_merge_request_email }

      let_it_be(:current_user) { create(:user) }
      let_it_be_with_reload(:reviewer) { create(:user) }

      before do
        update_custom_notification(:change_reviewer_merge_request, u_guest_custom, resource: project)
        update_custom_notification(:change_reviewer_merge_request, u_custom_global)
      end

      it 'sends emails to relevant users only', :aggregate_failures do
        expect do
          notification.changed_reviewer_of_merge_request(merge_request, current_user, [])
        end.to enqueue_mail_with(Notify, :changed_reviewer_of_merge_request_email, reviewer, any_args)
          .and(enqueue_mail_with(Notify, :changed_reviewer_of_merge_request_email, merge_request.author, any_args))
          .and(enqueue_mail_with(Notify, :changed_reviewer_of_merge_request_email, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, :changed_reviewer_of_merge_request_email, u_participant_mentioned, any_args))
          .and(enqueue_mail_with(Notify, :changed_reviewer_of_merge_request_email, subscriber, any_args))
          .and(enqueue_mail_with(Notify, :changed_reviewer_of_merge_request_email, watcher_and_subscriber, any_args))
          .and(enqueue_mail_with(Notify, :changed_reviewer_of_merge_request_email, u_guest_watcher, any_args))
          .and(enqueue_mail_with(Notify, :changed_reviewer_of_merge_request_email, u_guest_custom, any_args))
          .and(enqueue_mail_with(Notify, :changed_reviewer_of_merge_request_email, u_custom_global, any_args))
          .and(not_enqueue_mail_with(Notify, :changed_reviewer_of_merge_request_email, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :changed_reviewer_of_merge_request_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :changed_reviewer_of_merge_request_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :changed_reviewer_of_merge_request_email, u_lazy_participant, any_args))
      end

      it 'adds "review requested" reason for new reviewer', :deliver_mails_inline do
        notification.changed_reviewer_of_merge_request(merge_request, current_user, [])

        merge_request.reviewers.each do |assignee|
          email = find_email_for(assignee)

          expect(email).to have_header('X-GitLab-NotificationReason', NotificationReason::REVIEW_REQUESTED)
        end
      end

      context 'participating notifications with reviewers' do
        let(:participant) { create(:user, username: 'user-participant') }
        let(:issuable) { merge_request }
        let(:notification_trigger) { notification.changed_reviewer_of_merge_request(merge_request, current_user, []) }

        it_behaves_like 'participating by reviewer notification'
      end

      it_behaves_like 'participating notifications' do
        let(:participant) { create(:user, username: 'user-participant') }
        let(:issuable) { merge_request }
        let(:notification_trigger) { notification.changed_reviewer_of_merge_request(merge_request, current_user, []) }
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { merge_request }
        let(:notification_trigger) { notification.changed_reviewer_of_merge_request(merge_request, current_user, []) }
      end

      context 'when an existing reviewer has unsubscribed but is not in the affected reviewer list' do
        let(:unsubscribed_reviewer) { create(:user) }
        let(:merge_request) { create(:merge_request, author: author, source_project: project, reviewers: [reviewer, unsubscribed_reviewer]) }

        it 'does not send email to the unsubscribed existing reviewer', :deliver_mails_inline do
          merge_request.subscriptions.create!(user: unsubscribed_reviewer, subscribed: false)
          # unsubscribed_reviewer was already a reviewer (unchanged); only reviewer is newly added.
          notification.changed_reviewer_of_merge_request(merge_request, current_user, [unsubscribed_reviewer])

          should_not_email(unsubscribed_reviewer)
          should_email(reviewer)
        end
      end

      context 'when a reviewer is removed' do
        let(:removed_reviewer) { create(:user) }

        it 'notifies the removed reviewer without the "review requested" reason', :deliver_mails_inline, :aggregate_failures do
          notification.changed_reviewer_of_merge_request(merge_request, current_user, [reviewer, removed_reviewer])

          email = find_email_for(removed_reviewer)

          expect(email).to be_present
          expect(email).not_to have_header('X-GitLab-NotificationReason', NotificationReason::REVIEW_REQUESTED)
        end
      end
    end

    describe '#change_in_merge_request_draft_status' do
      let(:merge_request) { create(:merge_request, author: author, source_project: project) }
      let(:mailer_method) { :change_in_merge_request_draft_status_email }

      let_it_be(:current_user) { create(:user) }

      it 'sends emails to relevant users only', :aggregate_failures do
        expect do
          notification.change_in_merge_request_draft_status(merge_request, current_user)
        end.to enqueue_mail_with(Notify, :change_in_merge_request_draft_status_email, merge_request.author, any_args)
          .and(enqueue_mail_with(Notify, :change_in_merge_request_draft_status_email, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, :change_in_merge_request_draft_status_email, subscriber, any_args))
          .and(enqueue_mail_with(Notify, :change_in_merge_request_draft_status_email, watcher_and_subscriber, any_args))
          .and(enqueue_mail_with(Notify, :change_in_merge_request_draft_status_email, u_guest_watcher, any_args))
          .and(not_enqueue_mail_with(Notify, :change_in_merge_request_draft_status_email, u_participant_mentioned, any_args))
          .and(not_enqueue_mail_with(Notify, :change_in_merge_request_draft_status_email, u_guest_custom, any_args))
          .and(not_enqueue_mail_with(Notify, :change_in_merge_request_draft_status_email, u_custom_global, any_args))
          .and(not_enqueue_mail_with(Notify, :change_in_merge_request_draft_status_email, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :change_in_merge_request_draft_status_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :change_in_merge_request_draft_status_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :change_in_merge_request_draft_status_email, u_lazy_participant, any_args))
      end

      it_behaves_like 'participating notifications' do
        let(:participant) { create(:user, username: 'user-participant') }
        let(:issuable) { merge_request }
        let(:notification_trigger) { notification.change_in_merge_request_draft_status(merge_request, u_disabled) }
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { merge_request }
        let(:notification_trigger) { notification.change_in_merge_request_draft_status(merge_request, u_disabled) }
      end
    end

    describe '#push_to_merge_request_with_data' do
      let(:new_commits_data) do
        [
          { short_id: 'a1b2c3d', title: 'First commit' },
          { short_id: 'a1b2c32', title: 'Second commit' }
        ]
      end

      let(:existing_commits_data) do
        [
          { short_id: '01d1131', title: 'Old first commit' },
          { short_id: '01d9939', title: 'Old last commit' }
        ]
      end

      # Watch-level user who participates in the merge request (here, by authoring a note) but
      # has not explicitly subscribed. They should still receive the push email because
      # participation trumps the Watch-level exclusion of push_to_merge_request.
      # See gitlab-org/gitlab#599785.
      let_it_be(:watcher_and_participant) { create(:user).tap { |user| create_global_setting_for(user, :watch) } }

      before do
        update_custom_notification(:push_to_merge_request, u_guest_custom, resource: project)
        update_custom_notification(:push_to_merge_request, u_custom_global)
        project.add_maintainer(watcher_and_participant)
        create(:note_on_merge_request, project: project, noteable: merge_request, author: watcher_and_participant)
        allow(::Notify).to receive(:push_to_merge_request_email).and_call_original
      end

      it 'notifies the assignee, subscribers and participating watchers, but not other watchers' do
        expect do
          notification.push_to_merge_request_with_data(
            merge_request,
            merge_request.author,
            new_commits_data: new_commits_data,
            total_new_commits_count: 2,
            existing_commits_data: existing_commits_data,
            total_existing_commits_count: 50
          )
        end.to enqueue_mail_with(Notify, :push_to_merge_request_email, assignee, any_args)
          .and(enqueue_mail_with(Notify, :push_to_merge_request_email, u_guest_custom, any_args))
          .and(enqueue_mail_with(Notify, :push_to_merge_request_email, u_custom_global, any_args))
          .and(enqueue_mail_with(Notify, :push_to_merge_request_email, u_participant_mentioned, any_args))
          .and(enqueue_mail_with(Notify, :push_to_merge_request_email, subscriber, any_args))
          .and(enqueue_mail_with(Notify, :push_to_merge_request_email, watcher_and_subscriber, any_args))
          .and(enqueue_mail_with(Notify, :push_to_merge_request_email, watcher_and_participant, any_args))
          .and(not_enqueue_mail_with(Notify, :push_to_merge_request_email, u_watcher, any_args))
          .and(not_enqueue_mail_with(Notify, :push_to_merge_request_email, u_guest_watcher, any_args))
          .and(not_enqueue_mail_with(Notify, :push_to_merge_request_email, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :push_to_merge_request_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :push_to_merge_request_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :push_to_merge_request_email, u_lazy_participant, any_args))
      end

      it 'sends emails to the correct recipients with pre-computed commit data' do
        notification.push_to_merge_request_with_data(
          merge_request,
          merge_request.author,
          new_commits_data: new_commits_data,
          total_new_commits_count: 2,
          existing_commits_data: existing_commits_data,
          total_existing_commits_count: 50
        )

        expect(Notify).to have_received(:push_to_merge_request_email).at_least(:once).with(
          subscriber.id, merge_request.id, merge_request.author.id, "subscribed",
          new_commits: new_commits_data, total_new_commits_count: 2,
          existing_commits: existing_commits_data, total_existing_commits_count: 50
        )
      end

      it 'does not notify a custom-level participant who disabled push_to_merge_request' do
        custom_participant = create(:user)
        project.add_maintainer(custom_participant)
        create_notification_setting(custom_participant, project, :custom)
        update_custom_notification(:push_to_merge_request, custom_participant, resource: project, value: false)
        merge_request.assignees << custom_participant

        expect do
          notification.push_to_merge_request_with_data(
            merge_request,
            merge_request.author,
            new_commits_data: new_commits_data,
            total_new_commits_count: 2,
            existing_commits_data: existing_commits_data,
            total_existing_commits_count: 50
          )
        end.to not_enqueue_mail_with(Notify, :push_to_merge_request_email, custom_participant, any_args)
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { merge_request }
        let(:notification_trigger) do
          notification.push_to_merge_request_with_data(
            merge_request,
            u_disabled,
            new_commits_data: new_commits_data,
            total_new_commits_count: 2,
            existing_commits_data: existing_commits_data,
            total_existing_commits_count: 50
          )
        end
      end
    end

    describe '#relabel_merge_request' do
      let(:group_label_1) { create(:group_label, group: group, title: 'Group Label 1', merge_requests: [merge_request]) }
      let(:group_label_2) { create(:group_label, group: group, title: 'Group Label 2') }
      let(:label_1) { create(:label, project: project, title: 'Label 1', merge_requests: [merge_request]) }
      let(:label_2) { create(:label, project: project, title: 'Label 2') }
      let!(:subscriber_to_group_label_1) { create(:user) { |u| group_label_1.toggle_subscription(u, project) } }
      let!(:subscriber_1_to_group_label_2) { create(:user) { |u| group_label_2.toggle_subscription(u, project) } }
      let!(:subscriber_2_to_group_label_2) { create(:user) { |u| group_label_2.toggle_subscription(u) } }
      let!(:subscriber_to_group_label_2_on_another_project) { create(:user) { |u| group_label_2.toggle_subscription(u, another_project) } }
      let!(:subscriber_to_label_1) { create(:user) { |u| label_1.toggle_subscription(u, project) } }
      let!(:subscriber_to_label_2) { create(:user) { |u| label_2.toggle_subscription(u, project) } }

      it "doesn't send email to anyone but subscribers of the given labels" do
        expect do
          notification.relabeled_merge_request(merge_request, [group_label_2, label_2], u_disabled)
        end.to enqueue_mail_with(Notify, :relabeled_merge_request_email, subscriber_1_to_group_label_2, any_args)
          .and(enqueue_mail_with(Notify, :relabeled_merge_request_email, subscriber_2_to_group_label_2, any_args))
          .and(enqueue_mail_with(Notify, :relabeled_merge_request_email, subscriber_to_label_2, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_merge_request_email, subscriber_to_label_1, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_merge_request_email, subscriber_to_group_label_1, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_merge_request_email, subscriber_to_group_label_2_on_another_project, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_merge_request_email, assignee, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_merge_request_email, merge_request.author, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_merge_request_email, u_watcher, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_merge_request_email, u_participant_mentioned, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_merge_request_email, subscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_merge_request_email, watcher_and_subscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_merge_request_email, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_merge_request_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :relabeled_merge_request_email, u_lazy_participant, any_args))
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { merge_request }
        let(:notification_trigger) { notification.relabeled_merge_request(merge_request, [group_label_2, label_2], u_disabled) }
      end
    end

    describe '#removed_milestone on MergeRequest' do
      let(:mailer_method) { :removed_milestone_merge_request_email }
      let(:milestone) { create(:milestone, project: project, merge_requests: [merge_request]) }
      let!(:subscriber_to_new_milestone) { create(:user) { |u| merge_request.toggle_subscription(u, project) } }

      it_behaves_like 'altered milestone notification' do
        let(:notification_target)  { merge_request }
        let(:notification_trigger) { notification.removed_milestone(merge_request, merge_request.author) }
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { merge_request }
        let(:notification_trigger) { notification.removed_milestone(merge_request, merge_request.author) }
      end
    end

    describe '#changed_milestone on MergeRequest' do
      let(:mailer_method) { :changed_milestone_merge_request_email }
      let(:new_milestone) { create(:milestone, project: project, merge_requests: [merge_request]) }
      let!(:subscriber_to_new_milestone) { create(:user) { |u| merge_request.toggle_subscription(u, project) } }

      it_behaves_like 'altered milestone notification' do
        let(:notification_target)  { merge_request }
        let(:notification_trigger) { notification.changed_milestone(merge_request, new_milestone, merge_request.author) }
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { merge_request }
        let(:notification_trigger) { notification.changed_milestone(merge_request, new_milestone, merge_request.author) }
      end
    end

    describe '#merge_request_unmergeable' do
      it "sends email to merge request author" do
        expect do
          notification.merge_request_unmergeable(merge_request)
        end.to enqueue_mail_with(Notify, :merge_request_unmergeable_email, merge_request.author, any_args)
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { merge_request }
        let(:notification_trigger) { notification.merge_request_unmergeable(merge_request) }
      end

      describe 'when merge_when_pipeline_succeeds is true' do
        before do
          merge_request.update!(
            merge_when_pipeline_succeeds: true,
            merge_user: create(:user)
          )
        end

        it "sends email to merge request author and merge_user" do
          expect do
            notification.merge_request_unmergeable(merge_request)
          end.to enqueue_mail_with(Notify, :merge_request_unmergeable_email, merge_request.author, any_args)
            .and(enqueue_mail_with(Notify, :merge_request_unmergeable_email, merge_request.merge_user, any_args))
        end
      end
    end

    describe '#closed_merge_request' do
      let(:mailer_method) { :closed_merge_request_email }

      before do
        update_custom_notification(:close_merge_request, u_guest_custom, resource: project)
        update_custom_notification(:close_merge_request, u_custom_global)
      end

      it 'notifies the assignee, watchers and subscribers, but not unsubscribers or disabled users' do
        expect do
          notification.close_mr(merge_request, u_disabled)
        end.to enqueue_mail_with(Notify, :closed_merge_request_email, assignee, any_args)
          .and(enqueue_mail_with(Notify, :closed_merge_request_email, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, :closed_merge_request_email, u_guest_watcher, any_args))
          .and(enqueue_mail_with(Notify, :closed_merge_request_email, u_guest_custom, any_args))
          .and(enqueue_mail_with(Notify, :closed_merge_request_email, u_custom_global, any_args))
          .and(enqueue_mail_with(Notify, :closed_merge_request_email, u_participant_mentioned, any_args))
          .and(enqueue_mail_with(Notify, :closed_merge_request_email, subscriber, any_args))
          .and(enqueue_mail_with(Notify, :closed_merge_request_email, watcher_and_subscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :closed_merge_request_email, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :closed_merge_request_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :closed_merge_request_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :closed_merge_request_email, u_lazy_participant, any_args))
      end

      it_behaves_like 'participating notifications' do
        let(:participant) { create(:user, username: 'user-participant') }
        let(:issuable) { merge_request }
        let(:notification_trigger) { notification.close_mr(merge_request, u_disabled) }
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { merge_request }
        let(:notification_trigger) { notification.close_mr(merge_request, u_disabled) }
      end
    end

    describe '#merged_merge_request' do
      let(:mailer_method) { :merged_merge_request_email }

      before do
        update_custom_notification(:merge_merge_request, u_guest_custom, resource: project)
        update_custom_notification(:merge_merge_request, u_custom_global)
      end

      it 'notifies the assignee, watchers and subscribers, but not unsubscribers or disabled users' do
        expect do
          notification.merge_mr(merge_request, u_disabled)
        end.to enqueue_mail_with(Notify, :merged_merge_request_email, assignee, any_args)
          .and(enqueue_mail_with(Notify, :merged_merge_request_email, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, :merged_merge_request_email, u_guest_watcher, any_args))
          .and(enqueue_mail_with(Notify, :merged_merge_request_email, u_guest_custom, any_args))
          .and(enqueue_mail_with(Notify, :merged_merge_request_email, u_custom_global, any_args))
          .and(enqueue_mail_with(Notify, :merged_merge_request_email, u_participant_mentioned, any_args))
          .and(enqueue_mail_with(Notify, :merged_merge_request_email, subscriber, any_args))
          .and(enqueue_mail_with(Notify, :merged_merge_request_email, watcher_and_subscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :merged_merge_request_email, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :merged_merge_request_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :merged_merge_request_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :merged_merge_request_email, u_lazy_participant, any_args))
      end

      it "notifies the merger when the pipeline succeeds is true" do
        merge_request.merge_when_pipeline_succeeds = true

        expect do
          notification.merge_mr(merge_request, u_watcher)
        end.to enqueue_mail_with(Notify, :merged_merge_request_email, u_watcher, any_args)
      end

      it "does not notify the merger when the pipeline succeeds is false" do
        merge_request.merge_when_pipeline_succeeds = false

        expect do
          notification.merge_mr(merge_request, u_watcher)
        end.to not_enqueue_mail_with(Notify, :merged_merge_request_email, u_watcher, any_args)
      end

      it "notifies the merger when the pipeline succeeds is false but they've opted into notifications about their activity" do
        merge_request.merge_when_pipeline_succeeds = false
        author.notified_of_own_activity = true

        expect do
          notification.merge_mr(merge_request, author)
        end.to enqueue_mail_with(Notify, :merged_merge_request_email, author, any_args)
      end

      it_behaves_like 'participating notifications' do
        let(:participant) { create(:user, username: 'user-participant') }
        let(:issuable) { merge_request }
        let(:notification_trigger) { notification.merge_mr(merge_request, u_disabled) }
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { merge_request }
        let(:notification_trigger) { notification.merge_mr(merge_request, u_disabled) }
      end
    end

    describe '#reopen_merge_request' do
      let(:mailer_method) { :merge_request_status_email }

      before do
        update_custom_notification(:reopen_merge_request, u_guest_custom, resource: project)
        update_custom_notification(:reopen_merge_request, u_custom_global)
      end

      it 'notifies the assignee, watchers and subscribers, but not unsubscribers or disabled users' do
        expect do
          notification.reopen_mr(merge_request, u_disabled)
        end.to enqueue_mail_with(Notify, :merge_request_status_email, assignee, any_args)
          .and(enqueue_mail_with(Notify, :merge_request_status_email, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, :merge_request_status_email, u_participant_mentioned, any_args))
          .and(enqueue_mail_with(Notify, :merge_request_status_email, subscriber, any_args))
          .and(enqueue_mail_with(Notify, :merge_request_status_email, watcher_and_subscriber, any_args))
          .and(enqueue_mail_with(Notify, :merge_request_status_email, u_guest_watcher, any_args))
          .and(enqueue_mail_with(Notify, :merge_request_status_email, u_guest_custom, any_args))
          .and(enqueue_mail_with(Notify, :merge_request_status_email, u_custom_global, any_args))
          .and(not_enqueue_mail_with(Notify, :merge_request_status_email, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :merge_request_status_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :merge_request_status_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :merge_request_status_email, u_lazy_participant, any_args))
      end

      it_behaves_like 'participating notifications' do
        let(:participant) { create(:user, username: 'user-participant') }
        let(:issuable) { merge_request }
        let(:notification_trigger) { notification.reopen_mr(merge_request, u_disabled) }
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { merge_request }
        let(:notification_trigger) { notification.reopen_mr(merge_request, u_disabled) }
      end
    end

    describe "#resolve_all_discussions" do
      let(:mailer_method) { :resolved_all_discussions_email }

      it 'notifies the assignee, watchers and subscribers, but not unsubscribers or disabled users' do
        expect do
          notification.resolve_all_discussions(merge_request, u_disabled)
        end.to enqueue_mail_with(Notify, :resolved_all_discussions_email, assignee, any_args)
          .and(enqueue_mail_with(Notify, :resolved_all_discussions_email, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, :resolved_all_discussions_email, u_participant_mentioned, any_args))
          .and(enqueue_mail_with(Notify, :resolved_all_discussions_email, subscriber, any_args))
          .and(enqueue_mail_with(Notify, :resolved_all_discussions_email, watcher_and_subscriber, any_args))
          .and(enqueue_mail_with(Notify, :resolved_all_discussions_email, u_guest_watcher, any_args))
          .and(not_enqueue_mail_with(Notify, :resolved_all_discussions_email, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :resolved_all_discussions_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :resolved_all_discussions_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :resolved_all_discussions_email, u_lazy_participant, any_args))
      end

      it_behaves_like 'participating notifications' do
        let(:participant) { create(:user, username: 'user-participant') }
        let(:issuable) { merge_request }
        let(:notification_trigger) { notification.resolve_all_discussions(merge_request, u_disabled) }
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { merge_request }
        let(:notification_trigger) { notification.resolve_all_discussions(merge_request, u_disabled) }
      end
    end

    describe '#merge_when_pipeline_succeeds' do
      let(:mailer_method) { :merge_when_pipeline_succeeds_email }

      before do
        update_custom_notification(:merge_when_pipeline_succeeds, u_guest_custom, resource: project)
        update_custom_notification(:merge_when_pipeline_succeeds, u_custom_global)
      end

      it 'send notification that merge will happen when pipeline succeeds' do
        expect do
          notification.merge_when_pipeline_succeeds(merge_request, assignee)
        end.to enqueue_mail_with(Notify, :merge_when_pipeline_succeeds_email, merge_request.author, any_args)
          .and(enqueue_mail_with(Notify, :merge_when_pipeline_succeeds_email, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, :merge_when_pipeline_succeeds_email, subscriber, any_args))
          .and(enqueue_mail_with(Notify, :merge_when_pipeline_succeeds_email, u_guest_custom, any_args))
          .and(enqueue_mail_with(Notify, :merge_when_pipeline_succeeds_email, u_custom_global, any_args))
          .and(not_enqueue_mail_with(Notify, :merge_when_pipeline_succeeds_email, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :merge_when_pipeline_succeeds_email, u_disabled, any_args))
      end

      it 'does not send notification if the custom event is disabled' do
        update_custom_notification(:merge_when_pipeline_succeeds, u_guest_custom, resource: project, value: false)
        update_custom_notification(:merge_when_pipeline_succeeds, u_custom_global, resource: nil, value: false)

        expect do
          notification.merge_when_pipeline_succeeds(merge_request, assignee)
        end.to not_enqueue_mail_with(Notify, :merge_when_pipeline_succeeds_email, u_guest_custom, any_args)
          .and(not_enqueue_mail_with(Notify, :merge_when_pipeline_succeeds_email, u_custom_global, any_args))
      end

      it 'sends notification to participants even if the custom event is disabled' do
        update_custom_notification(:merge_when_pipeline_succeeds, merge_request.author, resource: project, value: false)
        update_custom_notification(:merge_when_pipeline_succeeds, u_watcher, resource: project, value: false)
        update_custom_notification(:merge_when_pipeline_succeeds, subscriber, resource: project, value: false)

        expect do
          notification.merge_when_pipeline_succeeds(merge_request, assignee)
        end.to enqueue_mail_with(Notify, :merge_when_pipeline_succeeds_email, merge_request.author, any_args)
          .and(enqueue_mail_with(Notify, :merge_when_pipeline_succeeds_email, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, :merge_when_pipeline_succeeds_email, subscriber, any_args))
      end

      it_behaves_like 'participating notifications' do
        let(:participant) { create(:user, username: 'user-participant') }
        let(:issuable) { merge_request }
        let(:notification_trigger) { notification.merge_when_pipeline_succeeds(merge_request, u_disabled) }
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { merge_request }
        let(:notification_trigger) { notification.merge_when_pipeline_succeeds(merge_request, u_disabled) }
      end
    end

    describe '#review_requested_of_merge_request' do
      let(:merge_request) { create(:merge_request, author: author, source_project: project, reviewers: [reviewer]) }
      let(:mailer) { double }

      let_it_be(:current_user) { create(:user) }
      let_it_be_with_reload(:reviewer) { create(:user) }

      it 'sends email to reviewer', :aggregate_failures do
        expect do
          notification.review_requested_of_merge_request(merge_request, current_user, reviewer)
        end.to enqueue_mail_with(Notify, :request_review_merge_request_email, reviewer, any_args)
          .and(not_enqueue_mail_with(Notify, :request_review_merge_request_email, merge_request.author, any_args))
          .and(not_enqueue_mail_with(Notify, :request_review_merge_request_email, u_watcher, any_args))
          .and(not_enqueue_mail_with(Notify, :request_review_merge_request_email, u_participant_mentioned, any_args))
          .and(not_enqueue_mail_with(Notify, :request_review_merge_request_email, subscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :request_review_merge_request_email, watcher_and_subscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :request_review_merge_request_email, u_guest_watcher, any_args))
          .and(not_enqueue_mail_with(Notify, :request_review_merge_request_email, u_guest_custom, any_args))
          .and(not_enqueue_mail_with(Notify, :request_review_merge_request_email, u_custom_global, any_args))
          .and(not_enqueue_mail_with(Notify, :request_review_merge_request_email, unsubscriber, any_args))
          .and(not_enqueue_mail_with(Notify, :request_review_merge_request_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :request_review_merge_request_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :request_review_merge_request_email, u_lazy_participant, any_args))
      end

      it 'deliver email immediately' do
        allow(Notify).to receive(:request_review_merge_request_email)
                           .with(Integer, Integer, Integer, String).and_return(mailer)
        expect(mailer).to receive(:deliver_later).with({})

        notification.review_requested_of_merge_request(merge_request, current_user, reviewer)
      end

      it 'adds "review requested" reason for new reviewer', :deliver_mails_inline do
        notification.review_requested_of_merge_request(merge_request, current_user, reviewer)

        merge_request.reviewers.each do |reviewer|
          email = find_email_for(reviewer)

          expect(email).to have_header('X-GitLab-NotificationReason', NotificationReason::REVIEW_REQUESTED)
        end
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { merge_request }
        let(:notification_trigger) { notification.review_requested_of_merge_request(merge_request, current_user, reviewer) }
      end

      context 'when the reviewer has unsubscribed from the merge request' do
        it 'still sends email to the reviewer', :deliver_mails_inline do
          merge_request.subscriptions.create!(user: reviewer, subscribed: false)
          notification.review_requested_of_merge_request(merge_request, current_user, reviewer)

          should_email(reviewer)
        end
      end
    end
  end

  context 'guest user in private project' do
    let_it_be(:private_project) { create(:project, :private) }
    let_it_be(:guest) { create(:user) }
    let_it_be(:developer) { create(:user) }
    let(:merge_request) { create(:merge_request, source_project: private_project, assignees: [assignee]) }
    let(:merge_request1) { create(:merge_request, source_project: private_project, assignees: [assignee], description: "cc @#{guest.username}") }
    let(:note) { create(:note, noteable: merge_request, project: private_project) }

    before_all do
      private_project.add_developer(assignee)
      private_project.add_developer(developer)
      private_project.add_guest(guest)
    end

    before do
      reset_delivered_emails!
    end

    it 'filters out guests when new note is created' do
      expect do
        notification.new_note(note)
      end.to not_enqueue_mail_with(Notify, :note_merge_request_email, guest, any_args)
        .and(enqueue_mail_with(Notify, :note_merge_request_email, assignee, any_args))
    end

    it 'filters out guests when new merge request is created' do
      expect do
        notification.new_merge_request(merge_request1, developer)
      end.to not_enqueue_mail_with(Notify, :new_merge_request_email, guest, any_args)
        .and(enqueue_mail_with(Notify, :new_merge_request_email, assignee, any_args))
    end

    it 'filters out guests when merge request is closed' do
      expect do
        notification.close_mr(merge_request, developer)
      end.to not_enqueue_mail_with(Notify, :closed_merge_request_email, guest, any_args)
        .and(enqueue_mail_with(Notify, :closed_merge_request_email, assignee, any_args))
    end

    it 'filters out guests when merge request is reopened' do
      expect do
        notification.reopen_mr(merge_request, developer)
      end.to not_enqueue_mail_with(Notify, :merge_request_status_email, guest, any_args)
        .and(enqueue_mail_with(Notify, :merge_request_status_email, assignee, any_args))
    end

    it 'filters out guests when merge request is merged' do
      expect do
        notification.merge_mr(merge_request, developer)
      end.to not_enqueue_mail_with(Notify, :merged_merge_request_email, guest, any_args)
        .and(enqueue_mail_with(Notify, :merged_merge_request_email, assignee, any_args))
    end
  end

  describe '#new_review' do
    let(:project) { create(:project, :repository) }
    let(:user) { create(:user) }
    let(:user2) { create(:user) }
    let(:reviewer) { create(:user) }
    let(:merge_request) { create(:merge_request, source_project: project, assignees: [user, user2], author: create(:user)) }
    let(:review) { create(:review, merge_request: merge_request, project: project, author: reviewer) }
    let(:note) { create(:diff_note_on_merge_request, project: project, noteable: merge_request, author: reviewer, review: review) }

    before do
      build_team(review.project)
      add_users(review.project)
      add_user_subscriptions(merge_request)
      project.add_maintainer(merge_request.author)
      project.add_maintainer(reviewer)
      merge_request.assignees.each { |assignee| project.add_maintainer(assignee) }

      create(
        :diff_note_on_merge_request,
        project: project,
        noteable: merge_request,
        author: reviewer,
        review: review,
        note: "cc @mention"
      )
    end

    it 'sends emails' do
      expect(Notify).not_to receive(:new_review_email).with(review.author.id, review.id)
      expect(Notify).not_to receive(:new_review_email).with(unsubscriber.id, review.id)
      merge_request.assignee_ids.each do |assignee_id|
        expect(Notify).to receive(:new_review_email).with(assignee_id, review.id).and_call_original
      end
      expect(Notify).to receive(:new_review_email).with(merge_request.author.id, review.id).and_call_original
      expect(Notify).to receive(:new_review_email).with(u_watcher.id, review.id).and_call_original
      expect(Notify).to receive(:new_review_email).with(u_mentioned.id, review.id).and_call_original
      expect(Notify).to receive(:new_review_email).with(subscriber.id, review.id).and_call_original
      expect(Notify).to receive(:new_review_email).with(watcher_and_subscriber.id, review.id).and_call_original
      expect(Notify).to receive(:new_review_email).with(subscribed_participant.id, review.id).and_call_original

      subject.new_review(review)
    end

    it 'passes the summary note id to the email' do
      allow(Notify).to receive(:new_review_email).and_call_original
      expect(Notify).to receive(:new_review_email).with(merge_request.author.id, review.id, note.id).and_call_original

      subject.new_review(review, note.id)
    end

    it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
      let(:notification_target)  { review }
      let(:notification_trigger) { subject.new_review(review) }
    end
  end
end
