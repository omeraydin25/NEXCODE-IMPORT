# frozen_string_literal: true

require 'spec_helper'

RSpec.describe NotificationService, :mailer, feature_category: :team_planning do
  include NotificationHelpers

  include_context 'with notification service setup'

  describe '#send_new_release_notifications' do
    let(:release) { create(:release, project: project, author: current_user) }
    let(:object) { release }
    let(:action) { notification.send_new_release_notifications(release) }
    let(:notification_method) { :new_release_email }

    before_all do
      build_team(project)

      update_custom_notification(:new_release, u_guest_custom, resource: project)
      update_custom_notification(:new_release, u_custom_global)
    end

    context 'when release author is blocked' do
      let(:current_user) { blocked_user }

      include_examples 'is not able to send notifications', check_delivery_jobs_queue: true
    end

    context 'when release author is a ghost' do
      let(:current_user) { ghost_user }

      include_examples 'is not able to send notifications', check_delivery_jobs_queue: true
    end

    context 'when recipients for a new release exist' do
      let(:current_user) { create(:user) }

      it 'notifies the expected users' do
        notification.send_new_release_notifications(release)

        expect_delivery_jobs_count(4)
        expect_enqueud_email(u_watcher.id, release, anything, mail: "new_release_email")
        expect_enqueud_email(u_guest_watcher.id, release, anything, mail: "new_release_email")
        expect_enqueud_email(u_custom_global.id, release, anything, mail: "new_release_email")
        expect_enqueud_email(u_guest_custom.id, release, anything, mail: "new_release_email")
      end
    end
  end

  describe 'Projects' do
    before_all do
      build_team(project)
      reset_delivered_emails!
    end

    describe '#group_was_transferred' do
      let(:group) { create(:group) }
      let(:owner) { create(:user) }

      before do
        group.add_owner(owner)
        reset_delivered_emails!
      end

      it 'sends email to group owners and maintainers' do
        expect do
          notification.group_was_transferred(group, 'old-path')
        end.to enqueue_mail_with(Notify, :group_was_transferred_email, group, owner, any_args)
      end

      context 'when group emails are disabled' do
        before do
          allow(group).to receive(:emails_disabled?).and_return(true)
        end

        it 'does not send any emails' do
          expect do
            notification.group_was_transferred(group, 'old-path')
          end.not_to have_enqueued_mail(Notify, :group_was_transferred_email)
        end
      end

      context 'when user has moved_project notification disabled' do
        before do
          owner.notification_settings_for(nil).update!(level: :custom, moved_project: false)
          reset_delivered_emails!
        end

        it 'does not send email' do
          expect do
            notification.group_was_transferred(group, 'old-path')
          end.to not_enqueue_mail_with(Notify, :group_was_transferred_email, group, owner, any_args)
        end
      end

      context 'when group has no direct members but has a parent' do
        let(:parent_group) { create(:group) }
        let(:parent_owner) { create(:user) }
        let(:child_group) { create(:group, parent: parent_group) }

        before do
          parent_group.add_owner(parent_owner)
          reset_delivered_emails!
        end

        it 'falls back to parent group members' do
          expect do
            notification.group_was_transferred(child_group, 'old-path')
          end.to enqueue_mail_with(Notify, :group_was_transferred_email, child_group, parent_owner, any_args)
        end
      end

      context 'when group has no members and no parent' do
        let(:empty_group) { create(:group) }

        it 'does not send any emails' do
          notification.group_was_transferred(empty_group, 'old-path')

          expect_no_delivery_jobs
        end
      end
    end

    describe '#project_was_moved' do
      context 'when notifications are disabled' do
        before do
          u_custom_global.global_notification_setting.update!(moved_project: false)
        end

        it 'does not send a notification' do
          expect do
            notification.project_was_moved(project, "gitlab/gitlab")
          end.to not_enqueue_mail_with(Notify, :project_was_moved_email, project, u_custom_global, any_args)
        end
      end

      context 'with users at both project and group level' do
        let(:maintainer) { create(:user) }
        let(:developer) { create(:user) }
        let(:group_owner) { create(:user) }
        let(:group_maintainer) { create(:user) }
        let(:group_developer) { create(:user) }
        let(:invited_user) { create(:user) }

        let!(:group) do
          create(:group, :public) do |group|
            project.group = group
            project.save!

            group.add_owner(group_owner)
            group.add_maintainer(group_maintainer)
            group.add_developer(group_developer)
            group.add_maintainer(maintainer)
            group.add_maintainer(blocked_user)
          end
        end

        before do
          project.add_maintainer(maintainer)
          project.add_developer(developer)
          project.add_maintainer(blocked_user)
          reset_delivered_emails!
        end

        it 'notifies the expected users' do
          expect do
            notification.project_was_moved(project, "gitlab/gitlab")
          end.to enqueue_mail_with(Notify, :project_was_moved_email, project, u_watcher, any_args)
            .and(enqueue_mail_with(Notify, :project_was_moved_email, project, u_participating, any_args))
            .and(enqueue_mail_with(Notify, :project_was_moved_email, project, u_lazy_participant, any_args))
            .and(enqueue_mail_with(Notify, :project_was_moved_email, project, u_custom_global, any_args))
            .and(not_enqueue_mail_with(Notify, :project_was_moved_email, project, u_guest_watcher, any_args))
            .and(not_enqueue_mail_with(Notify, :project_was_moved_email, project, u_guest_custom, any_args))
            .and(not_enqueue_mail_with(Notify, :project_was_moved_email, project, u_disabled, any_args))
            .and(enqueue_mail_with(Notify, :project_was_moved_email, project, maintainer, any_args))
            .and(enqueue_mail_with(Notify, :project_was_moved_email, project, group_owner, any_args))
            .and(enqueue_mail_with(Notify, :project_was_moved_email, project, group_maintainer, any_args))
            .and(not_enqueue_mail_with(Notify, :project_was_moved_email, project, group_developer, any_args))
            .and(not_enqueue_mail_with(Notify, :project_was_moved_email, project, developer, any_args))
            .and(not_enqueue_mail_with(Notify, :project_was_moved_email, project, blocked_user, any_args))
        end
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { project }
        let(:notification_trigger) { notification.project_was_moved(project, "gitlab/gitlab") }
      end

      context 'users not having access to the new location' do
        it 'does not send email' do
          old_user = create(:user)
          ProjectAuthorization.create!(project: project, user: old_user, access_level: Gitlab::Access::GUEST)

          move_to_child_group(project)
          reset_delivered_emails!

          expect do
            notification.project_was_moved(project, "gitlab/gitlab")
          end.to enqueue_mail_with(Notify, :project_was_moved_email, project, g_watcher, any_args)
            .and(enqueue_mail_with(Notify, :project_was_moved_email, project, g_global_watcher, any_args))
            .and(enqueue_mail_with(Notify, :project_was_moved_email, project, project.creator, any_args))
            .and(not_enqueue_mail_with(Notify, :project_was_moved_email, project, old_user, any_args))
        end
      end
    end

    context 'user with notifications disabled' do
      describe '#project_exported' do
        it 'does not send the export email' do
          notification.project_exported(project, u_disabled)

          expect_no_delivery_jobs
        end
      end

      describe '#project_not_exported' do
        it 'does not send the export failure email' do
          notification.project_not_exported(project, u_disabled, ['error'])

          expect_no_delivery_jobs
        end
      end
    end

    context 'user with notifications enabled' do
      describe '#project_exported' do
        it 'sends the export email to the user' do
          expect do
            notification.project_exported(project, u_participating)
          end.to enqueue_mail_with(Notify, :project_was_exported_email, u_participating, project)
        end

        it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
          let(:notification_target)  { project }
          let(:notification_trigger) { notification.project_exported(project, u_participating) }
        end
      end

      describe '#project_not_exported' do
        it 'sends the export failure email to the user' do
          expect do
            notification.project_not_exported(project, u_participating, ['error'])
          end.to enqueue_mail_with(Notify, :project_was_not_exported_email, u_participating, project, any_args)
        end

        it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
          let(:notification_target)  { project }
          let(:notification_trigger) { notification.project_not_exported(project, u_participating, ['error']) }
        end
      end
    end
  end

  describe 'GroupMember' do
    let_it_be(:added_user) { create(:user) }

    describe '#new_access_request' do
      context 'recipients' do
        let(:maintainer) { create(:user) }
        let(:owner) { create(:user) }
        let(:developer) { create(:user) }

        let!(:group) do
          create(:group, :public) do |group|
            group.add_owner(owner)
            group.add_maintainer(maintainer)
            group.add_developer(developer)
          end
        end

        before do
          reset_delivered_emails!
        end

        it 'sends notification only to group owners' do
          expect do
            group.request_access(added_user)
          end.to enqueue_mail_with(Members::AccessRequestedMailer, :email, any_args)

          expect(ActionMailer::MailDeliveryJob).to have_been_enqueued.once
        end

        it_behaves_like 'group emails are disabled', check_delivery_jobs_queue: true do
          let(:notification_target)  { group }
          let(:notification_trigger) { group.request_access(added_user) }

          before do
            group.update_attribute(:emails_enabled, false)
          end
        end
      end

      it_behaves_like 'sends access request notification limited to the most recently active group owners' do
        let(:group) { create(:group, :public) }
        let(:notification_trigger) { group.request_access(added_user) }
      end
    end
  end

  describe 'ProjectMember' do
    let_it_be(:added_user) { create(:user) }

    describe '#new_access_request' do
      context 'for a project in a user namespace' do
        context 'recipients' do
          let(:developer) { create(:user) }
          let(:maintainer) { create(:user) }

          let!(:project) do
            create(:project, :public) do |project|
              project.add_developer(developer)
              project.add_maintainer(maintainer)
            end
          end

          before do
            reset_delivered_emails!
          end

          it 'sends notification only to project maintainers' do
            expect do
              project.request_access(added_user)
            end.to have_enqueued_mail(Members::AccessRequestedMailer, :email).at_least(:once)
          end

          it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
            let(:notification_target)  { project }
            let(:notification_trigger) { project.request_access(added_user) }

            before do
              project.project_setting.update_attribute(:emails_enabled, false)
            end
          end
        end

        it_behaves_like 'sends access request notification limited to the most recently active project maintainers' do
          let(:notification_trigger) { project.request_access(added_user) }
        end
      end

      context 'for a project in a group' do
        let(:group_owner) { create(:user) }
        let(:group) { create(:group, owners: group_owner) }

        context 'when the project has no maintainers' do
          context 'when the group has at least one owner' do
            let!(:project) { create(:project, :public, namespace: group) }

            before do
              reset_delivered_emails!
            end

            context 'recipients' do
              it 'sends notifications to the group owners' do
                expect do
                  project.request_access(added_user)
                end.to enqueue_mail_with(Members::AccessRequestedMailer, :email, any_args)

                expect(ActionMailer::MailDeliveryJob).to have_been_enqueued.once
              end
            end

            it_behaves_like 'sends access request notification limited to the most recently active group owners' do
              let(:group) { create(:group, :public) }
              let(:notification_trigger) { project.request_access(added_user) }
            end
          end

          context 'when the group does not have any owners' do
            let(:group) { create(:group) }
            let!(:project) { create(:project, :public, namespace: group) }

            context 'recipients' do
              before do
                reset_delivered_emails!
              end

              it 'does not send any notifications' do
                project.request_access(added_user)

                expect_no_delivery_jobs
              end
            end
          end
        end

        context 'when the project has maintainers' do
          let(:maintainer) { create(:user) }
          let(:developer) { create(:user) }

          let!(:project) do
            create(:project, :public, namespace: group) do |project|
              project.add_maintainer(maintainer)
              project.add_developer(developer)
            end
          end

          before do
            reset_delivered_emails!
          end

          context 'recipients' do
            it 'sends notifications only to project maintainers' do
              expect do
                project.request_access(added_user)
              end.to enqueue_mail_with(Members::AccessRequestedMailer, :email, any_args)

              expect(ActionMailer::MailDeliveryJob).to have_been_enqueued.once
            end
          end

          it_behaves_like 'sends access request notification limited to the most recently active project maintainers' do
            let(:project) { create(:project, :public, namespace: group) }
            let(:notification_trigger) { project.request_access(added_user) }
          end
        end
      end
    end
  end

  describe 'Pages domains' do
    let_it_be_with_reload(:project) { create(:project) }
    let_it_be_with_reload(:domain) { create(:pages_domain, project: project) }
    let_it_be(:u_blocked) { blocked_user }
    let_it_be(:u_silence) { create_user_with_notification(:disabled, 'silent', project) }
    let_it_be(:u_owner) { project.first_owner }
    let_it_be(:u_maintainer1) { create(:user) }
    let_it_be(:u_maintainer2) { create(:user) }
    let_it_be(:u_developer) { create(:user) }

    before_all do
      project.add_maintainer(u_blocked)
      project.add_maintainer(u_silence)
      project.add_maintainer(u_maintainer1)
      project.add_maintainer(u_maintainer2)
      project.add_developer(u_developer)
    end

    %i[
      pages_domain_enabled
      pages_domain_disabled
      pages_domain_verification_succeeded
      pages_domain_verification_failed
      pages_domain_auto_ssl_failed
    ].each do |sym|
      describe "##{sym}" do
        subject(:notify!) { notification.send(sym, domain) }

        it 'emails current watching maintainers and owners' do
          expect do
            notify!
          end.to have_only_enqueued_mail_with_args(
            Notify,
            :"#{sym}_email",
            [domain, u_maintainer1],
            [domain, u_maintainer2],
            [domain, u_owner]
          )
        end

        it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
          let(:notification_target)  { domain }
          let(:notification_trigger) { notify! }
        end

        it 'emails nobody if the project is missing' do
          domain.project = nil

          expect do
            notify!
          end.not_to have_enqueued_email(Notify, :"#{sym}_email")
        end
      end
    end
  end

  context 'Auto DevOps notifications' do
    describe '#autodevops_disabled' do
      let(:owner) { create(:user) }
      let(:namespace) { create(:namespace, owner: owner) }
      let(:project) { create(:project, :repository, :auto_devops, namespace: namespace) }
      let(:pipeline_user) { create(:user) }
      let(:pipeline) { create(:ci_pipeline, :failed, project: project, user: pipeline_user) }

      it 'emails project owner and user that triggered the pipeline' do
        project.add_developer(pipeline_user)

        expect do
          notification.autodevops_disabled(pipeline, [owner.email, pipeline_user.email])
        end.to have_enqueued_mail(Notify, :autodevops_disabled_email).with(a_kind_of(Ci::Pipeline), owner.email)
          .and(have_enqueued_mail(Notify, :autodevops_disabled_email).with(a_kind_of(Ci::Pipeline), pipeline_user.email))
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { project }
        let(:notification_trigger) { notification.autodevops_disabled(pipeline, [owner.email, pipeline_user.email]) }
      end
    end
  end

  describe 'Repository rewrite history' do
    let_it_be(:user) { create(:user) }

    describe '#repository_rewrite_history_success' do
      it 'emails the specified user only' do
        expect do
          notification.repository_rewrite_history_success(project, user)
        end.to enqueue_mail_with(Notify, :repository_rewrite_history_success_email, project, user)
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { project }
        let(:notification_trigger) { notification.repository_rewrite_history_success(project, user) }
      end
    end

    describe '#repository_rewrite_history_failure' do
      it 'emails the specified user only' do
        expect do
          notification.repository_rewrite_history_failure(project, user, 'Some error')
        end.to enqueue_mail_with(Notify, :repository_rewrite_history_failure_email, project, user, any_args)
      end

      it 'does not email a blocked user' do
        expect do
          notification.repository_rewrite_history_failure(project, blocked_user, 'Some error')
        end.not_to have_enqueued_mail(Notify, :repository_rewrite_history_failure_email)
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { project }
        let(:notification_trigger) { notification.repository_rewrite_history_failure(project, user, 'Some error') }
      end
    end
  end

  describe 'Repository cleanup' do
    let_it_be(:user) { create(:user) }

    describe '#repository_cleanup_success' do
      it 'emails the specified user only' do
        expect do
          notification.repository_cleanup_success(project, user)
        end.to enqueue_mail_with(Notify, :repository_cleanup_success_email, project, user)
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { project }
        let(:notification_trigger) { notification.repository_cleanup_success(project, user) }
      end
    end

    describe '#repository_cleanup_failure' do
      it 'emails the specified user only' do
        expect do
          notification.repository_cleanup_failure(project, user, 'Some error')
        end.to enqueue_mail_with(Notify, :repository_cleanup_failure_email, project, user, any_args)
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { project }
        let(:notification_trigger) { notification.repository_cleanup_failure(project, user, 'Some error') }
      end
    end
  end

  context 'Remote mirror notifications' do
    describe '#remote_mirror_update_failed' do
      let(:remote_mirror) { create(:remote_mirror, project: project) }
      let(:u_blocked) { blocked_user }
      let_it_be(:u_silence) { create_user_with_notification(:disabled, 'silent-maintainer', project) }
      let(:u_owner) { project.first_owner }
      let_it_be(:u_maintainer1) { create(:user) }
      let_it_be(:u_maintainer2) { create(:user) }
      let_it_be(:u_developer) { create(:user) }

      before do
        project.add_maintainer(u_blocked)
        project.add_maintainer(u_silence)
        project.add_maintainer(u_maintainer1)
        project.add_maintainer(u_maintainer2)
        project.add_developer(u_developer)

        reset_delivered_emails!
      end

      it 'emails current watching maintainers and owners' do
        expect do
          notification.remote_mirror_update_failed(remote_mirror)
        end.to have_only_enqueued_mail_with_args(
          Notify,
          :remote_mirror_update_failed_email,
          [remote_mirror.id, u_maintainer1.id],
          [remote_mirror.id, u_maintainer2.id],
          [remote_mirror.id, u_owner.id]
        )
      end

      it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
        let(:notification_target)  { project }
        let(:notification_trigger) { notification.remote_mirror_update_failed(remote_mirror) }
      end
    end
  end

  describe '#prometheus_alerts_fired' do
    let_it_be(:project) { create(:project) }
    let_it_be(:master) { create(:user) }
    let_it_be(:developer) { create(:user) }
    let_it_be(:alert) { create(:alert_management_alert, project: project) }

    before_all do
      project.add_maintainer(master)
    end

    it 'sends the email to owners and masters' do
      expect(Notify).to receive(:prometheus_alert_fired_email).with(project, master, alert).and_call_original
      expect(Notify).to receive(:prometheus_alert_fired_email).with(project, project.first_owner, alert).and_call_original
      expect(Notify).not_to receive(:prometheus_alert_fired_email).with(project, developer, alert)

      subject.prometheus_alerts_fired(project, [alert])
    end

    it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
      let(:notification_target)  { project }
      let(:notification_trigger) { subject.prometheus_alerts_fired(project, [alert]) }
    end
  end

  describe '#inactive_project_deletion_warning' do
    let_it_be(:deletion_date) { Date.current }
    let_it_be(:project) { create(:project) }
    let_it_be(:maintainer) { create(:user) }
    let_it_be(:developer) { create(:user) }

    before do
      project.add_maintainer(maintainer)
      project.add_developer(developer)
    end

    subject { notification.inactive_project_deletion_warning(project, deletion_date) }

    it "sends email to project owners and maintainers" do
      expect { subject }.to have_enqueued_email(
        project,
        maintainer,
        deletion_date,
        mail: "inactive_project_deletion_warning_email"
      )
    end

    it "does not send email to developers" do
      expect { subject }.not_to have_enqueued_email(
        project,
        developer,
        deletion_date,
        mail: "inactive_project_deletion_warning_email"
      )
    end
  end

  describe 'project scheduled for deletion' do
    let_it_be(:user) { create(:user) }
    let_it_be_with_refind(:project) { create(:project) }

    context 'when project emails are disabled' do
      before do
        allow(project).to receive(:emails_disabled?).and_return(true)
      end

      it 'does not send any emails' do
        expect(Notify).not_to receive(:project_scheduled_for_deletion)

        subject.project_scheduled_for_deletion(project)
      end
    end

    context 'when project emails are enabled' do
      before do
        allow(project).to receive(:emails_disabled?).and_return(false)
      end

      context 'when user is owner' do
        it 'sends email' do
          expect(Notify).to receive(:project_scheduled_for_deletion).with(project.first_owner.id, project.id).and_call_original

          subject.project_scheduled_for_deletion(project)
        end

        context 'when owner is blocked' do
          it 'does not send email' do
            project.owner.block!

            expect(Notify).not_to receive(:project_scheduled_for_deletion)

            subject.project_scheduled_for_deletion(project)
          end
        end
      end

      context 'when project has multiple owners' do
        it 'sends email to all owners' do
          project.add_owner(user)

          expect(Notify).to receive(:project_scheduled_for_deletion).with(project.first_owner.id, project.id).and_call_original
          expect(Notify).to receive(:project_scheduled_for_deletion).with(user.id, project.id).and_call_original

          subject.project_scheduled_for_deletion(project)
        end
      end

      context 'when project has no direct owners but belongs to a group with owners' do
        let_it_be(:group) { create(:group) }
        let_it_be(:project) { create(:project, group: group) }
        let_it_be(:group_owner) { create(:user) }

        before do
          group.add_owner(group_owner)
          # Ensure project has no direct owners
          project.members.owners.delete_all if project.members.owners.any?
        end

        it 'sends email to group owners' do
          expect(Notify).to receive(:project_scheduled_for_deletion).with(group_owner.id, project.id).and_call_original

          subject.project_scheduled_for_deletion(project)
        end
      end
    end
  end

  describe 'group scheduled for deletion' do
    let_it_be_with_reload(:user) { create(:user) }
    let_it_be(:group) { create(:group) }

    context 'when group emails are disabled' do
      before do
        allow(group).to receive(:emails_disabled?).and_return(true)
      end

      it 'does not send any emails' do
        expect(Notify).not_to receive(:group_scheduled_for_deletion)

        subject.group_scheduled_for_deletion(group)
      end
    end

    context 'when group emails are enabled' do
      before do
        allow(group).to receive(:emails_disabled?).and_return(false)
      end

      context 'when user is owner' do
        it 'sends email' do
          group.add_owner(user)

          expect(Notify).to receive(:group_scheduled_for_deletion).with(user.id, group.id).and_call_original

          subject.group_scheduled_for_deletion(group)
        end

        context 'when owner is blocked' do
          it 'does not send email' do
            group.add_owner(user)
            user.block!

            expect(Notify).not_to receive(:group_scheduled_for_deletion)

            subject.group_scheduled_for_deletion(group)
          end
        end
      end

      context 'when group has multiple owners' do
        let_it_be(:another_user) { create(:user) }

        it 'sends email to all owners' do
          group.add_owner(user)
          group.add_owner(another_user)

          expect(Notify).to receive(:group_scheduled_for_deletion).with(user.id, group.id).and_call_original
          expect(Notify).to receive(:group_scheduled_for_deletion).with(another_user.id, group.id).and_call_original

          subject.group_scheduled_for_deletion(group)
        end
      end
    end
  end
end
