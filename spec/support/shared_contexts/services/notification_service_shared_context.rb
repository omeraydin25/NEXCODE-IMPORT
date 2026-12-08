# frozen_string_literal: true

# rubocop:disable RSpec/MultipleMemoizedHelpers -- Tests a lot of notifications so we need to share the setup to make it more efficient
RSpec.shared_context 'with notification service setup' do
  let_it_be(:parent_group, freeze: true) { create(:group, :public) }
  let_it_be(:child_group, freeze: true) { create(:group, :public, parent: parent_group) }

  let_it_be_with_refind(:project) { create(:project, :public) }
  let_it_be_with_refind(:assignee) { create(:user) }

  let_it_be(:pg_watcher, freeze: true) do
    # Parent group member: global=disabled, parent_group=watch, child_group=global
    create_user_with_notification(:watch, 'parent_group_watcher', parent_group).tap do |user|
      user.notification_settings_for(nil).disabled!
    end
  end

  let_it_be(:pg_disabled, freeze: true) do
    # Parent group member: global=global, parent_group=disabled, child_group=global
    create_user_with_notification(:disabled, 'parent_group_disabled', parent_group).tap do |user|
      user.notification_settings_for(nil).global!
    end
  end

  let_it_be(:pg_mention, freeze: true) do
    # Parent group member: global=global, parent_group=mention, child_group=global
    create_user_with_notification(:mention, 'parent_group_mention', parent_group).tap do |user|
      user.notification_settings_for(nil).global!
    end
  end

  let_it_be(:pg_participant, freeze: true) do
    # Parent group member: global=global, parent_group=participating, child_group=global
    create_user_with_notification(:participating, 'parent_group_participant', parent_group).tap do |user|
      user.notification_settings_for(nil).global!
    end
  end

  let_it_be(:g_watcher, freeze: true) do
    # Group member: global=disabled, group=watch
    create_user_with_notification(:watch, 'group_watcher', child_group).tap do |user|
      user.notification_settings_for(nil).disabled!
      child_group.add_maintainer(user)
    end
  end

  let_it_be(:g_global_watcher, freeze: true) do
    # Group member: global=watch, group=global
    create(:user).tap do |user|
      create_global_setting_for(user, :watch)
      child_group.add_maintainer(user)
    end
  end

  let_it_be(:u_watcher, freeze: true) do
    create(:user).tap { |user| create_global_setting_for(user, :watch) }
  end

  let_it_be(:u_participating, freeze: true) do
    create(:user).tap { |user| create_global_setting_for(user, :participating) }
  end

  let_it_be(:u_participant_mentioned, freeze: true) do
    create(:user, username: 'participant').tap { |user| create_global_setting_for(user, :participating) }
  end

  let_it_be(:u_disabled, freeze: true) do
    create(:user).tap { |user| create_global_setting_for(user, :disabled) }
  end

  let_it_be(:u_mentioned, freeze: true) do
    create(:user, username: 'mention').tap { |user| create_global_setting_for(user, :mention) }
  end

  let_it_be(:u_committer, freeze: true) { create(:user, username: 'committer') }

  let_it_be(:u_not_mentioned, freeze: true) do
    create(:user, username: 'regular').tap { |user| create_global_setting_for(user, :participating) }
  end

  let_it_be(:u_outsider_mentioned, freeze: true) { create(:user, username: 'outsider') }

  let_it_be(:u_custom_global, freeze: true) do
    create(:user, username: 'custom_global').tap { |user| create_global_setting_for(user, :custom) }
  end

  let_it_be(:u_lazy_participant, freeze: true) do
    # User to be participant by default
    # This user does not contain any record in notification settings table
    # It should be treated with a :participating notification_level
    create(:user, username: 'lazy-participant')
  end

  let_it_be(:u_guest_watcher, freeze: true) { create(:user, username: 'guest_watching') }
  let_it_be(:u_guest_custom, freeze: true) { create(:user, username: 'guest_custom') }

  let_it_be(:subscriber, freeze: true) { create(:user) }
  let_it_be(:unsubscriber, freeze: true) { create(:user) }
  let_it_be(:unsubscribed_mentioned, freeze: true) { create(:user, username: 'unsubscribed_mentioned') }
  let_it_be(:subscribed_participant, freeze: true) { create(:user).tap { |user| create_global_setting_for(user, :participating) } }
  let_it_be(:watcher_and_subscriber, freeze: true) { create(:user).tap { |user| create_global_setting_for(user, :watch) } }

  let_it_be(:ghost_user, freeze: true) { Users::Internal.in_organization(project.organization).ghost }
  let_it_be(:blocked_user, freeze: true) { create(:user, :blocked) }

  let(:notification) { described_class.new }

  around(:example, :deliver_mails_inline) do |example|
    # This is a temporary `around` hook until all the examples check the
    # background jobs queue instead of the delivered emails array.
    # `perform_enqueued_jobs` makes the ActiveJob jobs (e.g. mailer jobs) run inline
    # compared to `Sidekiq::Testing.inline!` which makes the Sidekiq jobs run inline.
    perform_enqueued_jobs { example.run }
  end

  shared_examples 'altered milestone notification' do
    it 'sends the email to the correct people' do
      expect do
        notification_trigger
      end.to enqueue_mail_with(Notify, mailer_method, subscriber_to_new_milestone, any_args)
        .and(enqueue_mail_with(Notify, mailer_method, notification_target.assignees.first, any_args))
        .and(enqueue_mail_with(Notify, mailer_method, u_watcher, any_args))
        .and(enqueue_mail_with(Notify, mailer_method, u_guest_watcher, any_args))
        .and(enqueue_mail_with(Notify, mailer_method, u_participant_mentioned, any_args))
        .and(enqueue_mail_with(Notify, mailer_method, subscriber, any_args))
        .and(enqueue_mail_with(Notify, mailer_method, subscribed_participant, any_args))
        .and(enqueue_mail_with(Notify, mailer_method, watcher_and_subscriber, any_args))
        .and(not_enqueue_mail_with(Notify, mailer_method, u_guest_custom, any_args))
        .and(not_enqueue_mail_with(Notify, mailer_method, u_committer, any_args))
        .and(not_enqueue_mail_with(Notify, mailer_method, unsubscriber, any_args))
        .and(not_enqueue_mail_with(Notify, mailer_method, u_participating, any_args))
        .and(not_enqueue_mail_with(Notify, mailer_method, u_lazy_participant, any_args))
        .and(not_enqueue_mail_with(Notify, mailer_method, notification_target.author, any_args))
        .and(not_enqueue_mail_with(Notify, mailer_method, u_disabled, any_args))
        .and(not_enqueue_mail_with(Notify, mailer_method, u_custom_global, any_args))
        .and(not_enqueue_mail_with(Notify, mailer_method, u_mentioned, any_args))
    end
  end

  shared_examples 'is not able to send notifications' do |check_delivery_jobs_queue: false|
    it 'does not send any notification' do
      user_1 = create(:user)
      recipient_1 = NotificationRecipient.new(user_1, :custom, custom_action: :new_release)
      allow(NotificationRecipients::BuildService).to receive(:build_new_release_recipients).and_return([recipient_1])

      expect(Gitlab::AppLogger).to receive(:warn).with(message: 'Skipping sending notifications', user: current_user.id, klass: object.class.to_s, object_id: object.id)

      if check_delivery_jobs_queue
        expect do
          action
        end.to not_enqueue_mail_with(Notify, notification_method, u_mentioned, any_args)
          .and(not_enqueue_mail_with(Notify, notification_method, u_guest_watcher, any_args))
          .and(not_enqueue_mail_with(Notify, notification_method, user_1, any_args))
          .and(not_enqueue_mail_with(Notify, notification_method, current_user, any_args))
      else
        action

        should_not_email(u_mentioned)
        should_not_email(u_guest_watcher)
        should_not_email(user_1)
        should_not_email(current_user)
      end
    end
  end

  # Next shared examples are intended to test notifications of "participants"
  #
  # they take the following parameters:
  # * issuable
  # * notification trigger
  # * participant
  #
  shared_examples 'participating by note notification' do
    it 'emails the participant' do
      create(:note_on_issue, noteable: issuable, project_id: project.id, note: 'anything', author: participant)

      expect do
        notification_trigger
      end.to enqueue_mail_with(Notify, mailer_method, participant, any_args)
    end

    context 'for subgroups' do
      before do
        move_to_child_group(project)
      end

      it 'emails the participant' do
        create(:note_on_issue, noteable: issuable, project_id: project.id, note: 'anything', author: pg_participant)

        expect do
          notification_trigger
        end.to enqueue_mail_with(Notify, mailer_method, pg_participant, any_args)
      end
    end
  end

  shared_examples 'participating by assignee notification' do
    it 'emails the participant' do
      issuable.assignees << participant

      expect do
        notification_trigger
      end.to enqueue_mail_with(Notify, mailer_method, participant, any_args)
    end
  end

  shared_examples 'participating by author notification' do
    it 'emails the participant' do
      issuable.author = participant

      expect do
        notification_trigger
      end.to enqueue_mail_with(Notify, mailer_method, participant, any_args)
    end
  end

  shared_examples_for 'participating notifications' do
    it_behaves_like 'participating by note notification'
    it_behaves_like 'participating by author notification'
    it_behaves_like 'participating by assignee notification'
  end

  def build_team(project)
    create_notification_setting(u_guest_watcher, project, :watch)
    create_notification_setting(u_guest_custom, project, :custom)

    project.add_maintainer(u_watcher)
    project.add_maintainer(u_participating)
    project.add_maintainer(u_participant_mentioned)
    project.add_maintainer(u_disabled)
    project.add_maintainer(u_mentioned)
    project.add_maintainer(u_committer)
    project.add_maintainer(u_not_mentioned)
    project.add_maintainer(u_lazy_participant)
    project.add_maintainer(u_custom_global)
  end

  def move_to_child_group(project)
    project.update!(namespace_id: child_group.id)
  end

  def add_users(project)
    project.add_maintainer(subscribed_participant)
    project.add_maintainer(subscriber)
    project.add_maintainer(unsubscriber)
    project.add_maintainer(watcher_and_subscriber)
    project.add_maintainer(unsubscribed_mentioned)
  end

  def add_user_subscriptions(issuable)
    issuable.subscriptions.create!(user: unsubscribed_mentioned, project: project, subscribed: false)
    issuable.subscriptions.create!(user: subscriber, project: project, subscribed: true)
    issuable.subscriptions.create!(user: subscribed_participant, project: project, subscribed: true)
    issuable.subscriptions.create!(user: unsubscriber, project: project, subscribed: false)
    # Make the watcher a subscriber to detect dupes
    issuable.subscriptions.create!(user: watcher_and_subscriber, project: project, subscribed: true)
  end
end
# rubocop:enable RSpec/MultipleMemoizedHelpers
