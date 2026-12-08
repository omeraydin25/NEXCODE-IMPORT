# frozen_string_literal: true

require 'spec_helper'

RSpec.describe NotificationService, :mailer, feature_category: :team_planning do
  include NotificationHelpers

  include_context 'with notification service setup'

  describe 'Notes' do
    describe 'issue note' do
      let_it_be(:project) { create(:project, :private) }
      let_it_be_with_reload(:issue) { create(:issue, project: project, assignees: [assignee]) }
      let_it_be_with_reload(:mentioned_issue) { create(:issue, assignees: issue.assignees) }
      let_it_be_with_reload(:author) { create(:user) }

      let(:note) { create(:note_on_issue, author: author, noteable: issue, project_id: issue.project_id, note: '@mention referenced, @unsubscribed_mentioned and @outsider also') }

      subject { notification.new_note(note) }

      describe 'issue_email_participants' do
        before do
          allow(Notify).to receive(:service_desk_new_note_email)
                             .with(Integer, Integer, IssueEmailParticipant).and_return(mailer)

          allow(::Gitlab::Email::IncomingEmail).to receive_messages(enabled?: true, supports_wildcard?: true)
        end

        let_it_be_with_reload(:project) { create(:project) }
        let_it_be(:support_bot) { create(:support_bot) }
        let(:mailer) { double(deliver_later: true) }
        let(:issue) { create(:issue, project: project, author: support_bot) }
        let(:work_item) { create(:work_item, :ticket, project: project, author: support_bot) }
        let(:noteable) { issue }

        let(:note) { create(:note, noteable: noteable, project: project) }

        subject(:notification_service) { described_class.new }

        shared_examples 'notification with exact metric events' do |number_of_events|
          it 'adds metric event' do
            metric_transaction = double('Gitlab::Metrics::WebTransaction', increment: true, observe: true)
            allow(::Gitlab::Metrics::BackgroundTransaction).to receive(:current).and_return(metric_transaction)
            expect(metric_transaction).to receive(:add_event)
              .with(:service_desk_new_note_email).exactly(number_of_events).times

            subject.new_note(note)
          end
        end

        shared_examples 'no participants are notified' do
          it 'does not send the email' do
            expect(Notify).not_to receive(:service_desk_new_note_email)

            subject.new_note(note)
          end

          it_behaves_like 'notification with exact metric events', 0
        end

        shared_examples 'about sending service desk emails' do
          it_behaves_like 'no participants are notified'

          context 'when issue email participants exist and note not confidential' do
            let!(:issue_email_participant) { noteable.issue_email_participants.create!(email: 'service.desk@example.com') }

            before do
              noteable.update!(external_author: 'service.desk@example.com')
              project.update!(service_desk_enabled: true)
            end

            it 'sends the email' do
              expect(Notify).to receive(:service_desk_new_note_email)
                .with(noteable.id, note.id, issue_email_participant)

              notification_service.new_note(note)
            end

            it_behaves_like 'notification with exact metric events', 1

            context 'when service desk is disabled' do
              before do
                project.update!(service_desk_enabled: false)
              end

              it_behaves_like 'no participants are notified'
            end

            context 'with multiple external participants' do
              let!(:other_external_participant) { noteable.issue_email_participants.create!(email: 'user@example.com') }

              it 'sends emails' do
                expect(Notify).to receive(:service_desk_new_note_email)
                  .with(noteable.id, note.id, IssueEmailParticipant).twice

                notification_service.new_note(note)
              end

              context 'when note is from an external participant' do
                shared_examples 'only sends one Service Desk notification email' do
                  it 'sends one email' do
                    expect(Notify).not_to receive(:service_desk_new_note_email)
                      .with(noteable.id, note.id, non_recipient)

                    expect(Notify).to receive(:service_desk_new_note_email)
                      .with(noteable.id, note.id, recipient)

                    notification_service.new_note(note)
                  end
                end

                shared_examples 'charges the limiter with the filtered recipient count' do
                  it 'charges the limiter with the count excluding the note author' do
                    expect_next_instance_of(::ServiceDesk::EmailRateLimiter) do |limiter|
                      expect(limiter).to receive(:rate_limit_batch!).with(1).and_return(false)
                    end

                    notification_service.new_note(note)
                  end

                  it 'still sends to the other recipient under a limit the unfiltered count would trip',
                    :clean_gitlab_redis_rate_limiting do
                    project.update!(service_desk_enabled: true)
                    create(:plan_limits, plan: project.root_namespace.actual_plan,
                      service_desk_outbound_emails_per_hour: 1)

                    expect(Notify).to receive(:service_desk_new_note_email)
                      .with(noteable.id, note.id, recipient)

                    notification_service.new_note(note)
                  end
                end

                let!(:note) do
                  create(
                    :note_on_issue,
                    author: support_bot,
                    noteable: noteable,
                    project_id: noteable.project_id,
                    note: '@mention referenced, unsubscribed_mentioned and @outsider also'
                  )
                end

                context 'and the note is from the external issue author' do
                  let(:non_recipient) { issue_email_participant }
                  let(:recipient) { other_external_participant }
                  let!(:note_metadata) do
                    create(:note_metadata, note: note, email_participant: issue_email_participant.email)
                  end

                  it_behaves_like 'only sends one Service Desk notification email'
                  it_behaves_like 'charges the limiter with the filtered recipient count'
                end

                context 'and the note is from another external participant' do
                  let(:non_recipient) { other_external_participant }
                  let(:recipient) { issue_email_participant }
                  let!(:note_metadata) do
                    create(:note_metadata, note: note, email_participant: other_external_participant.email)
                  end

                  it_behaves_like 'only sends one Service Desk notification email'

                  context 'and the external note auhor email has different format' do
                    let(:non_recipient) { other_external_participant }
                    let(:recipient) { issue_email_participant }
                    let!(:note_metadata) do
                      create(:note_metadata, note: note, email_participant: 'USER@example.com')
                    end

                    it_behaves_like 'only sends one Service Desk notification email'
                  end
                end
              end
            end
          end

          context 'when issue email participants exist and note is confidential' do
            let(:note) { create(:note, noteable: noteable, project: project, confidential: true) }
            let!(:issue_email_participant) { noteable.issue_email_participants.create!(email: 'service.desk@example.com') }

            before do
              noteable.update!(external_author: 'service.desk@example.com')
              project.update!(service_desk_enabled: true)
            end

            it_behaves_like 'no participants are notified'
          end
        end

        include_examples 'about sending service desk emails'

        context 'when noteable is a work item ticket' do
          let(:noteable) { work_item }

          include_examples 'about sending service desk emails'
        end

        context 'when the namespace is over the Service Desk email rate limit' do
          let!(:issue_email_participant) do
            noteable.issue_email_participants.create!(email: 'service.desk@example.com')
          end

          let!(:other_external_participant) { noteable.issue_email_participants.create!(email: 'user@example.com') }

          before do
            project.update!(service_desk_enabled: true)
          end

          context 'with the feature flag disabled' do
            before do
              stub_feature_flags(service_desk_email_rate_limit: false)
            end

            it 'sends the emails as before' do
              expect(Notify).to receive(:service_desk_new_note_email)
                .with(noteable.id, note.id, IssueEmailParticipant).twice

              notification_service.new_note(note)
            end
          end

          context 'with the feature flag enabled' do
            before do
              create(:plan_limits, plan: project.root_namespace.actual_plan,
                service_desk_outbound_emails_per_hour: 1)
            end

            it 'does not send any email in the batch (all-or-none)' do
              expect(Notify).not_to receive(:service_desk_new_note_email)

              notification_service.new_note(note)
            end

            it 'posts exactly one internal suppression note' do
              note

              expect { notification_service.new_note(note) }
                .to change { noteable.notes.count }.by(1)

              suppression_note = noteable.notes.last
              expect(suppression_note).to be_confidential
              expect(suppression_note.note).not_to include('service.desk@example.com', 'user@example.com')
            end

            it 'does not post a second suppression note for a second comment in the same window' do
              notification_service.new_note(note)

              second_note = create(:note, noteable: noteable, project: project)

              expect { notification_service.new_note(second_note) }
                .not_to change { noteable.notes.count }
            end
          end
        end
      end

      describe '#new_note' do
        before_all do
          build_team(project)
          project.add_maintainer(issue.author)
          project.add_maintainer(assignee)
          project.add_maintainer(author)

          @u_custom_off = create_user_with_notification(:custom, 'custom_off')
          project.add_guest(@u_custom_off)

          create(
            :note_on_issue,
            author: @u_custom_off,
            noteable: issue,
            project_id: issue.project_id,
            note: 'i think subscribed_participant should see this'
          )

          update_custom_notification(:new_note, u_guest_custom, resource: project)
          update_custom_notification(:new_note, u_custom_global)
        end

        context 'with users' do
          before_all do
            add_users(project)
            add_user_subscriptions(issue)
          end

          before do
            reset_delivered_emails!
          end

          it 'sends emails to recipients', :aggregate_failures do
            subject

            expect_delivery_jobs_count(10)
            expect_enqueud_email(u_watcher.id, note.id, nil, mail: "note_issue_email")
            expect_enqueud_email(note.noteable.author.id, note.id, nil, mail: "note_issue_email")
            expect_enqueud_email(note.noteable.assignees.first.id, note.id, nil, mail: "note_issue_email")
            expect_enqueud_email(u_custom_global.id, note.id, nil, mail: "note_issue_email")
            expect_enqueud_email(u_mentioned.id, note.id, "mentioned", mail: "note_issue_email")
            expect_enqueud_email(subscriber.id, note.id, "subscribed", mail: "note_issue_email")
            expect_enqueud_email(watcher_and_subscriber.id, note.id, "subscribed", mail: "note_issue_email")
            expect_enqueud_email(subscribed_participant.id, note.id, "subscribed", mail: "note_issue_email")
            expect_enqueud_email(@u_custom_off.id, note.id, nil, mail: "note_issue_email")
            expect_enqueud_email(unsubscribed_mentioned.id, note.id, "mentioned", mail: "note_issue_email")
          end

          it "emails the note author if they've opted into notifications about their activity" do
            note.author.notified_of_own_activity = true

            expect do
              notification.new_note(note)
            end.to enqueue_mail_with(Notify, :note_issue_email, note.author, note, "own_activity")
          end

          it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
            let(:notification_target)  { note }
            let(:notification_trigger) { notification.new_note(note) }
          end
        end

        it 'filters out "mentioned in" notes' do
          mentioned_note = SystemNoteService.cross_reference(mentioned_issue, issue, issue.author)
          reset_delivered_emails!

          notification.new_note(mentioned_note)

          expect_no_delivery_jobs
        end

        context 'participating' do
          context 'by note' do
            before do
              note.author = u_lazy_participant
              note.save!
            end

            it { expect { subject }.not_to have_enqueued_email(u_lazy_participant.id, note.id, mail: "note_issue_email") }
          end
        end

        context 'in project that belongs to a group' do
          let_it_be(:parent_group) { create(:group) }

          before do
            note.project.namespace_id = group.id
            group.add_member(u_watcher, GroupMember::MAINTAINER)
            group.add_member(u_custom_global, GroupMember::MAINTAINER)
            note.project.save!
            issue.reload # drops the project loaded before the move

            u_watcher.notification_settings_for(note.project).participating!
            u_watcher.notification_settings_for(group).global!
            update_custom_notification(:new_note, u_custom_global)
            reset_delivered_emails!
          end

          shared_examples 'new note notifications' do
            it 'sends notifications' do
              expect do
                notification.new_note(note)
              end.to enqueue_mail_with(Notify, :note_issue_email, note.noteable.author, any_args)
                .and(enqueue_mail_with(Notify, :note_issue_email, note.noteable.assignees.first, any_args))
                .and(enqueue_mail_with(Notify, :note_issue_email, u_mentioned, note, "mentioned"))
                .and(enqueue_mail_with(Notify, :note_issue_email, u_custom_global, note, nil))
                .and(not_enqueue_mail_with(Notify, :note_issue_email, u_guest_custom, any_args))
                .and(not_enqueue_mail_with(Notify, :note_issue_email, u_guest_watcher, any_args))
                .and(not_enqueue_mail_with(Notify, :note_issue_email, u_watcher, any_args))
                .and(not_enqueue_mail_with(Notify, :note_issue_email, note.author, any_args))
                .and(not_enqueue_mail_with(Notify, :note_issue_email, u_participating, any_args))
                .and(not_enqueue_mail_with(Notify, :note_issue_email, u_disabled, any_args))
                .and(not_enqueue_mail_with(Notify, :note_issue_email, u_lazy_participant, any_args))
            end
          end

          context 'which is a top-level group' do
            let!(:group) { parent_group }

            it_behaves_like 'new note notifications'

            it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
              let(:notification_target)  { note }
              let(:notification_trigger) { notification.new_note(note) }
            end
          end

          context 'which is a subgroup' do
            let!(:group) { create(:group, parent: parent_group) }

            it_behaves_like 'new note notifications'

            it 'overrides child objects with global level' do
              user = create(:user)
              parent_group.add_developer(user)
              user.notification_settings_for(parent_group).watch!
              reset_delivered_emails!

              notification.new_note(note)

              expect_enqueud_email(user.id, note.id, nil, mail: "note_issue_email")
            end
          end
        end
      end
    end

    context 'confidential issue note' do
      let(:author) { create(:user) }
      let(:non_member) { create(:user) }
      let(:member) { create(:user) }
      let(:guest) { create(:user) }
      let(:admin) { create(:admin) }
      let(:confidential_issue) { create(:issue, :confidential, project: project, author: author, assignees: [assignee]) }
      let(:note) { create(:note_on_issue, noteable: confidential_issue, project: project, note: "#{author.to_reference} #{assignee.to_reference} #{non_member.to_reference} #{member.to_reference} #{admin.to_reference}") }
      let(:guest_watcher) { create_user_with_notification(:watch, "guest-watcher-confidential") }

      subject { notification.new_note(note) }

      before do
        project.add_developer(member)
        project.add_guest(guest)
        reset_delivered_emails!
      end

      it 'filters out users that can not read the issue' do
        subject

        expect_delivery_jobs_count(4)
        expect_enqueud_email(author.id, note.id, "mentioned", mail: "note_issue_email")
        expect_enqueud_email(assignee.id, note.id, "mentioned", mail: "note_issue_email")
        expect_enqueud_email(member.id, note.id, "mentioned", mail: "note_issue_email")
        expect_enqueud_email(admin.id, note.id, "mentioned", mail: "note_issue_email")
      end

      context 'on project that belongs to subgroup' do
        let(:group_reporter) { create(:user) }
        let(:group_guest) { create(:user) }
        let(:parent_group) { create(:group) }
        let(:child_group) { create(:group, parent: parent_group) }
        let(:project) { create(:project, namespace: child_group) }

        context 'when user is group guest member' do
          before do
            parent_group.add_reporter(group_reporter)
            parent_group.add_guest(group_guest)
            group_guest.notification_settings_for(parent_group).watch!
            group_reporter.notification_settings_for(parent_group).watch!
            reset_delivered_emails!
          end

          it 'does not email guest user' do
            subject

            expect_enqueud_email(group_reporter.id, note.id, nil, mail: "note_issue_email")
            expect_not_enqueud_email(group_guest.id, "mentioned", mail: "note_issue_email")
          end
        end
      end
    end

    context 'issue note mention' do
      let_it_be(:issue) { create(:issue, project: project, assignees: [assignee]) }
      let_it_be_with_reload(:mentioned_issue) { create(:issue, assignees: issue.assignees) }
      let_it_be(:user_to_exclude) { create(:user) }
      let_it_be(:author) { create(:user) }

      let(:user_mentions) do
        other_members = [
          unsubscribed_mentioned,
          u_guest_watcher,
          pg_watcher,
          u_mentioned,
          u_not_mentioned,
          u_disabled,
          pg_disabled
        ]

        (issue.project.team.members + other_members).map(&:to_reference).join(' ')
      end

      let(:note) { create(:note_on_issue, author: author, noteable: issue, project_id: issue.project_id, note: note_content) }

      before_all do
        build_team(project)
        move_to_child_group(project)
        add_users(project)
        add_user_subscriptions(issue)
        project.add_maintainer(author)
      end

      before do
        reset_delivered_emails!
      end

      describe '#new_note' do
        it 'notifies parent group members with mention level' do
          note = create(:note_on_issue, noteable: issue, project_id: issue.project_id, note: "@#{pg_mention.username}")

          expect do
            notification.new_note(note)
          end.to enqueue_mail_with(Notify, :note_issue_email, pg_mention, any_args)
        end

        shared_examples 'correct team members are notified' do
          it 'notifies the team members' do
            expect do
              notification.new_note(note)
            end.to not_enqueue_mail_with(Notify, :note_issue_email, note.author, any_args)
              .and(not_enqueue_mail_with(Notify, :note_issue_email, u_disabled, any_args))
              .and(not_enqueue_mail_with(Notify, :note_issue_email, pg_disabled, any_args))

            expect(note.project.team.members).to include(unsubscribed_mentioned)

            note.project.team.members.each do |member|
              next if member.id == u_disabled.id
              next if member.id == note.author.id

              expect_enqueud_email(member.id, note.id, anything, mail: "note_issue_email")
            end

            expect_enqueud_email(u_guest_watcher.id, note.id, anything, mail: "note_issue_email")
            expect_enqueud_email(note.noteable.author.id, note.id, anything, mail: "note_issue_email")
            expect_enqueud_email(note.noteable.assignees.first.id, note.id, anything, mail: "note_issue_email")
            expect_enqueud_email(pg_watcher.id, note.id, anything, mail: "note_issue_email")
            expect_enqueud_email(u_mentioned.id, note.id, anything, mail: "note_issue_email")
            expect_enqueud_email(u_not_mentioned.id, note.id, anything, mail: "note_issue_email")
          end

          it 'filters out "mentioned in" notes' do
            mentioned_note = SystemNoteService.cross_reference(mentioned_issue, issue, issue.author)

            expect(Notify).not_to receive(:note_issue_email)
            notification.new_note(mentioned_note)
          end

          it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
            let(:notification_target)  { note }
            let(:notification_trigger) { notification.new_note(note) }
          end

          context 'when note is confidential' do
            let(:note) { create(:note_on_issue, author: author, noteable: issue, project_id: issue.project_id, note: note_content, confidential: true) }
            let(:guest) { create(:user) }

            it 'does not notify users that cannot read note' do
              project.add_guest(guest)
              reset_delivered_emails!

              expect do
                notification.new_note(note)
              end.to not_enqueue_mail_with(Notify, :note_issue_email, guest, any_args)
            end
          end
        end

        context 'when `@all` mention is used' do
          before_all do
            # user_to_exclude is in the note's project but is neither mentioned nor participating.
            project.add_maintainer(user_to_exclude)
          end

          let(:note_content) { "@all mentioned" }

          it "does not notify users who are not participating or mentioned" do
            reset_delivered_emails!

            expect do
              notification.new_note(note)
            end.to enqueue_mail_with(Notify, :note_issue_email, note.noteable.author, any_args)
              .and(not_enqueue_mail_with(Notify, :note_issue_email, user_to_exclude, any_args))
          end
        end

        context 'when users are individually mentioned' do
          # `user_mentions` is concatenanting individual user mentions
          # so that the end result is the same as `@all`.
          let(:note_content) { "#{user_mentions} mentioned" }

          it_behaves_like 'correct team members are notified'
        end
      end

      describe '#new_mentions_in_note' do
        let(:note_attributes) { { author: author, noteable: issue, project_id: issue.project_id, note: "Hello @#{u_mentioned.to_reference}" } }
        let(:note) { create(:note_on_issue, note_attributes) }

        it 'sends email to newly mentioned users' do
          expect do
            notification.new_mentions_in_note(note, [u_mentioned], author)
          end.to have_only_enqueued_mail_with_args(Notify, :note_issue_email, [u_mentioned.id, note.id, "mentioned"])
        end

        it 'does not send email when there are no new mentions' do
          expect do
            notification.new_mentions_in_note(note, [], author)
          end.not_to have_enqueued_mail(Notify, :note_issue_email)
        end

        it 'does not send email to users not in the new mentions list' do
          expect do
            notification.new_mentions_in_note(note, [u_mentioned], author)
          end.to not_enqueue_mail_with(Notify, :note_issue_email, u_disabled, any_args)
        end

        it 'filters out "mentioned in" system notes' do
          mentioned_note = SystemNoteService.cross_reference(mentioned_issue, issue, issue.author)

          expect do
            notification.new_mentions_in_note(mentioned_note, [u_mentioned], author)
          end.not_to have_enqueued_mail(Notify, :note_issue_email)
        end

        context 'when the author is blocked' do
          let(:blocked_author) { blocked_user }
          let(:note) { build_stubbed(:note_on_issue, note_attributes) }

          it 'does not send any notification' do
            expect do
              notification.new_mentions_in_note(note, [u_mentioned], blocked_author)
            end.not_to have_enqueued_mail(Notify, :note_issue_email)
          end
        end

        context 'when the author is a ghost' do
          let(:ghost_author) { ghost_user }
          let(:note) { build_stubbed(:note_on_issue, note_attributes) }

          it 'does not send any notification' do
            expect do
              notification.new_mentions_in_note(note, [u_mentioned], ghost_author)
            end.not_to have_enqueued_mail(Notify, :note_issue_email)
          end
        end

        context 'when the note has no noteable_type' do
          let(:note) { build_stubbed(:note_on_issue, note_attributes) }

          it 'returns true without sending notifications' do
            allow(note).to receive(:noteable_type).and_return(nil)

            expect(notification.new_mentions_in_note(note, [u_mentioned], author)).to be(true)
            expect_no_delivery_jobs
          end
        end
      end
    end

    context 'project snippet note' do
      let(:user_mentions) do
        other_members = [
          u_custom_global,
          u_guest_watcher,
          snippet.author, # snippet = note.noteable's author
          author, # note's author
          u_disabled,
          u_mentioned,
          u_not_mentioned
        ]

        (snippet.project.team.members + other_members).map(&:to_reference).join(' ')
      end

      let(:snippet) { create(:project_snippet, project: project, author: create(:user)) }
      let(:author) { create(:user) }
      let(:note) { create(:note_on_project_snippet, author: author, noteable: snippet, project_id: project.id, note: note_content) }

      describe '#new_note' do
        shared_examples 'correct team members are notified' do
          before do
            build_team(project)
            move_to_child_group(project)
            project.add_maintainer(author)

            # make sure these users can read the project snippet!
            project.add_guest(u_guest_watcher)
            project.add_guest(u_guest_custom)
            add_member_for_parent_group(pg_watcher, project)
            reset_delivered_emails!
          end

          it 'notifies the team members' do
            expect do
              notification.new_note(note)
            end.to not_enqueue_mail_with(Notify, :note_snippet_email, note.author, any_args)
              .and(not_enqueue_mail_with(Notify, :note_snippet_email, u_disabled, any_args))

            note.project.team.members.each do |member|
              next if member.id == u_disabled.id
              next if member.id == note.author.id

              expect_enqueud_email(member.id, note.id, anything, mail: "note_snippet_email")
            end

            expect_enqueud_email(u_custom_global.id, note.id, anything, mail: "note_snippet_email")
            expect_enqueud_email(u_guest_watcher.id, note.id, anything, mail: "note_snippet_email")
            expect_enqueud_email(note.noteable.author.id, note.id, anything, mail: "note_snippet_email")
            expect_enqueud_email(u_mentioned.id, note.id, anything, mail: "note_snippet_email")
            expect_enqueud_email(u_not_mentioned.id, note.id, anything, mail: "note_snippet_email")
          end
        end

        context 'when `@all` mention is used' do
          let(:user_to_exclude) { create(:user) }
          let(:note_content) { "@all mentioned" }

          before do
            project.add_maintainer(author)
            project.add_maintainer(user_to_exclude)

            reset_delivered_emails!
          end

          it "does not notify users who are not participating or mentioned" do
            expect do
              notification.new_note(note)
            end.to enqueue_mail_with(Notify, :note_snippet_email, note.noteable.author, any_args)
              .and(not_enqueue_mail_with(Notify, :note_snippet_email, user_to_exclude, any_args))
          end
        end

        context 'when users are individually mentioned' do
          # `user_mentions` is concatenanting individual user mentions
          # so that the end result is the same as `@all`.
          let(:note_content) { "#{user_mentions} mentioned" }

          it_behaves_like 'correct team members are notified'
        end
      end
    end

    context 'personal snippet note' do
      before do
        @u_participant           = create_global_setting_for(create(:user), :participating)
        @u_mentioned_level       = create_global_setting_for(create(:user, username: 'participator'), :mention)
        @u_note_author           = create(:user, username: 'note_author')
        @u_snippet_author        = create(:user, username: 'snippet_author')

        reset_delivered_emails!
      end

      let(:snippet) { create(:personal_snippet, :public, author: @u_snippet_author) }
      let(:note)    { create(:note_on_personal_snippet, noteable: snippet, note: '@mention note', author: @u_note_author) }

      let!(:notes) do
        [
          create(:note_on_personal_snippet, noteable: snippet, note: 'note', author: u_watcher),
          create(:note_on_personal_snippet, noteable: snippet, note: 'note', author: @u_participant),
          create(:note_on_personal_snippet, noteable: snippet, note: 'note', author: u_mentioned),
          create(:note_on_personal_snippet, noteable: snippet, note: 'note', author: u_disabled),
          create(:note_on_personal_snippet, noteable: snippet, note: 'note', author: @u_note_author)
        ]
      end

      describe '#new_note' do
        it 'notifies the participants' do
          expect do
            notification.new_note(note)
          end.to enqueue_mail_with(Notify, :note_snippet_email, u_watcher, any_args)
            .and(enqueue_mail_with(Notify, :note_snippet_email, @u_participant, any_args))
            .and(enqueue_mail_with(Notify, :note_snippet_email, @u_snippet_author, any_args))
            .and(enqueue_mail_with(Notify, :note_snippet_email, u_mentioned, any_args))
            .and(not_enqueue_mail_with(Notify, :note_snippet_email, @u_mentioned_level, any_args))
            .and(not_enqueue_mail_with(Notify, :note_snippet_email, @u_note_author, any_args))
        end
      end
    end

    context 'commit note' do
      let_it_be_with_reload(:project) { create(:project, :public, :repository) }
      let_it_be_with_reload(:note) { create(:note_on_commit, project: project) }

      before_all do
        build_team(project)
        move_to_child_group(project)
        update_custom_notification(:new_note, u_guest_custom, resource: project)
        update_custom_notification(:new_note, u_custom_global)
      end

      before do
        reset_delivered_emails!
        allow(note.noteable).to receive(:author).and_return(u_committer)
      end

      describe '#new_note, #perform_enqueued_jobs' do
        it 'notifies watchers, custom subscribers and the committer, but not the note author or disabled users' do
          expect do
            notification.new_note(note)
          end.to enqueue_mail_with(Notify, :note_commit_email, u_guest_watcher, any_args)
            .and(enqueue_mail_with(Notify, :note_commit_email, u_custom_global, any_args))
            .and(enqueue_mail_with(Notify, :note_commit_email, u_guest_custom, any_args))
            .and(enqueue_mail_with(Notify, :note_commit_email, u_committer, any_args))
            .and(enqueue_mail_with(Notify, :note_commit_email, u_watcher, any_args))
            .and(enqueue_mail_with(Notify, :note_commit_email, pg_watcher, any_args))
            .and(not_enqueue_mail_with(Notify, :note_commit_email, u_mentioned, any_args))
            .and(not_enqueue_mail_with(Notify, :note_commit_email, note.author, any_args))
            .and(not_enqueue_mail_with(Notify, :note_commit_email, u_participating, any_args))
            .and(not_enqueue_mail_with(Notify, :note_commit_email, u_disabled, any_args))
            .and(not_enqueue_mail_with(Notify, :note_commit_email, u_lazy_participant, any_args))
            .and(not_enqueue_mail_with(Notify, :note_commit_email, pg_disabled, any_args))
        end

        it 'notifies the mentioned user when the note mentions them' do
          note.update_attribute(:note, '@mention referenced')

          expect do
            notification.new_note(note)
          end.to enqueue_mail_with(Notify, :note_commit_email, u_guest_watcher, any_args)
            .and(enqueue_mail_with(Notify, :note_commit_email, u_committer, any_args))
            .and(enqueue_mail_with(Notify, :note_commit_email, u_watcher, any_args))
            .and(enqueue_mail_with(Notify, :note_commit_email, u_mentioned, any_args))
            .and(enqueue_mail_with(Notify, :note_commit_email, pg_watcher, any_args))
            .and(not_enqueue_mail_with(Notify, :note_commit_email, note.author, any_args))
            .and(not_enqueue_mail_with(Notify, :note_commit_email, u_participating, any_args))
            .and(not_enqueue_mail_with(Notify, :note_commit_email, u_disabled, any_args))
            .and(not_enqueue_mail_with(Notify, :note_commit_email, u_lazy_participant, any_args))
            .and(not_enqueue_mail_with(Notify, :note_commit_email, pg_disabled, any_args))
        end

        it 'does not notify the committer when their global level is mention' do
          create_global_setting_for(u_committer, :mention)

          expect do
            notification.new_note(note)
          end.to not_enqueue_mail_with(Notify, :note_commit_email, u_committer, any_args)
        end

        it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
          let(:notification_target)  { note }
          let(:notification_trigger) { notification.new_note(note) }
        end
      end
    end

    context "merge request diff note" do
      let_it_be_with_reload(:project) { create(:project, :repository) }
      let_it_be_with_reload(:user) { create(:user) }
      let_it_be(:merge_request) { create(:merge_request, source_project: project, assignees: [user], author: create(:user)) }
      let_it_be(:note) { create(:diff_note_on_merge_request, project: project, noteable: merge_request) }

      before_all do
        build_team(note.project)
        project.add_maintainer(merge_request.author)
        merge_request.assignees.each { |assignee| project.add_maintainer(assignee) }
      end

      describe '#new_note' do
        it "records sent notifications", :deliver_mails_inline do
          # 3 SentNotification are sent: the MR assignee and author, and the u_watcher
          expect(SentNotification).to receive(:record_note).with(note, any_args).exactly(3).times.and_call_original

          notification.new_note(note)

          expect(SentNotification.last(3).map(&:recipient).map(&:id))
            .to contain_exactly(*merge_request.assignees.pluck(:id), merge_request.author.id, u_watcher.id)
          expect(SentNotification.last.in_reply_to_discussion_id).to eq(note.discussion_id)
        end

        it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
          let(:notification_target)  { note }
          let(:notification_trigger) { notification.new_note(note) }
        end
      end
    end

    context 'design diff note' do
      include DesignManagementTestHelpers

      let_it_be(:design) { create(:design, :with_file) }
      let_it_be(:project) { design.project }
      let_it_be(:member_and_mentioned) { create(:user, developer_of: project) }
      let_it_be(:member_and_author_of_second_note) { create(:user, developer_of: project) }
      let_it_be(:member_and_not_mentioned) { create(:user, developer_of: project) }
      let_it_be(:non_member_and_mentioned) { create(:user) }
      let_it_be(:note) do
        create(
          :diff_note_on_design,
          noteable: design,
          note: "Hello #{member_and_mentioned.to_reference}, G'day #{non_member_and_mentioned.to_reference}"
        )
      end

      let_it_be(:note_2) do
        create(:diff_note_on_design, noteable: design, author: member_and_author_of_second_note)
      end

      context 'design management is enabled' do
        before do
          enable_design_management
        end

        it 'sends new note notifications', :aggregate_failures do
          expect do
            notification.new_note(note)
          end.to enqueue_mail_with(Notify, :note_design_email, design.authors.first, any_args)
            .and(enqueue_mail_with(Notify, :note_design_email, member_and_mentioned, any_args))
            .and(enqueue_mail_with(Notify, :note_design_email, member_and_author_of_second_note, any_args))
            .and(not_enqueue_mail_with(Notify, :note_design_email, member_and_not_mentioned, any_args))
            .and(not_enqueue_mail_with(Notify, :note_design_email, non_member_and_mentioned, any_args))
            .and(not_enqueue_mail_with(Notify, :note_design_email, note.author, any_args))
        end
      end

      context 'design management is disabled' do
        before do
          enable_design_management(false)
        end

        it 'does not notify anyone' do
          expect do
            notification.new_note(note)
          end.not_to have_enqueued_mail(Notify, :note_design_email)
        end
      end
    end
  end

  context 'wiki page note' do
    let_it_be_with_reload(:project) { create(:project, :public, :repository) }
    let_it_be_with_reload(:wiki_page_meta) { create(:wiki_page_meta, :for_wiki_page, container: project) }
    let_it_be_with_reload(:note) { create(:note, noteable: wiki_page_meta, project: project) }

    before_all do
      build_team(project)
      move_to_child_group(project)
      update_custom_notification(:new_note, u_guest_custom, resource: project)
      update_custom_notification(:new_note, u_custom_global)
    end

    before do
      reset_delivered_emails!
    end

    describe '#new_note, #perform_enqueued_jobs' do
      it 'notifies watchers and custom subscribers, but not the note author or disabled users' do
        expect do
          notification.new_note(note)
        end.to enqueue_mail_with(Notify, :note_wiki_page_email, u_guest_watcher, any_args)
          .and(enqueue_mail_with(Notify, :note_wiki_page_email, u_custom_global, any_args))
          .and(enqueue_mail_with(Notify, :note_wiki_page_email, u_guest_custom, any_args))
          .and(enqueue_mail_with(Notify, :note_wiki_page_email, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, :note_wiki_page_email, pg_watcher, any_args))
          .and(not_enqueue_mail_with(Notify, :note_wiki_page_email, u_mentioned, any_args))
          .and(not_enqueue_mail_with(Notify, :note_wiki_page_email, note.author, any_args))
          .and(not_enqueue_mail_with(Notify, :note_wiki_page_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :note_wiki_page_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :note_wiki_page_email, u_lazy_participant, any_args))
          .and(not_enqueue_mail_with(Notify, :note_wiki_page_email, pg_disabled, any_args))
      end

      it 'notifies the mentioned user when the note mentions them' do
        note.update_attribute(:note, '@mention referenced')

        expect do
          notification.new_note(note)
        end.to enqueue_mail_with(Notify, :note_wiki_page_email, u_guest_watcher, any_args)
          .and(enqueue_mail_with(Notify, :note_wiki_page_email, u_watcher, any_args))
          .and(enqueue_mail_with(Notify, :note_wiki_page_email, u_mentioned, any_args))
          .and(enqueue_mail_with(Notify, :note_wiki_page_email, pg_watcher, any_args))
          .and(not_enqueue_mail_with(Notify, :note_wiki_page_email, note.author, any_args))
          .and(not_enqueue_mail_with(Notify, :note_wiki_page_email, u_participating, any_args))
          .and(not_enqueue_mail_with(Notify, :note_wiki_page_email, u_disabled, any_args))
          .and(not_enqueue_mail_with(Notify, :note_wiki_page_email, u_lazy_participant, any_args))
          .and(not_enqueue_mail_with(Notify, :note_wiki_page_email, pg_disabled, any_args))
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { note }
        let(:notification_trigger) { notification.new_note(note) }
      end
    end
  end

  def add_member_for_parent_group(user, project)
    project.reload

    project.group.parent.add_maintainer(user)
  end
end
