# frozen_string_literal: true

require 'spec_helper'

RSpec.describe NotificationService, :mailer, feature_category: :team_planning do
  include NotificationHelpers

  let(:notification) { described_class.new }

  describe 'Pipelines' do
    describe '#pipeline_finished' do
      let_it_be_with_reload(:project) { create(:project, :public, :repository) }
      let_it_be(:u_member) { create(:user) }
      let_it_be(:u_watcher) { create_user_with_notification(:watch, 'watcher') }

      let_it_be(:u_custom_notification_unset) do
        create_user_with_notification(:custom, 'custom_unset')
      end

      let_it_be(:u_custom_notification_enabled) do
        user = create_user_with_notification(:custom, 'custom_enabled')
        update_custom_notification(:success_pipeline, user, resource: project)
        update_custom_notification(:failed_pipeline, user, resource: project)
        update_custom_notification(:fixed_pipeline, user, resource: project)
        user
      end

      let_it_be(:u_custom_notification_disabled) do
        user = create_user_with_notification(:custom, 'custom_disabled')
        update_custom_notification(:success_pipeline, user, resource: project, value: false)
        update_custom_notification(:failed_pipeline, user, resource: project, value: false)
        update_custom_notification(:fixed_pipeline, user, resource: project, value: false)
        user
      end

      let(:commit) { project.commit }

      def create_pipeline(user, status)
        create(
          :ci_pipeline, status,
          project: project,
          user: user,
          ref: 'refs/heads/master',
          sha: commit.id,
          before_sha: '00000000'
        )
      end

      before_all do
        project.add_maintainer(u_member)
        project.add_maintainer(u_watcher)
        project.add_maintainer(u_custom_notification_unset)
        project.add_maintainer(u_custom_notification_enabled)
        project.add_maintainer(u_custom_notification_disabled)
      end

      before do
        reset_delivered_emails!
      end

      context 'with a successful pipeline' do
        context 'when the creator has default settings' do
          it 'notifies nobody' do
            pipeline = create_pipeline(u_member, :success)
            notification.pipeline_finished(pipeline)
            expect_no_delivery_jobs
          end
        end

        context 'when the creator has watch set' do
          it 'notifies nobody' do
            pipeline = create_pipeline(u_watcher, :success)
            notification.pipeline_finished(pipeline)
            expect_no_delivery_jobs
          end
        end

        context 'when the creator has custom notifications, but without any set' do
          it 'notifies nobody' do
            pipeline = create_pipeline(u_custom_notification_unset, :success)
            notification.pipeline_finished(pipeline)
            expect_no_delivery_jobs
          end
        end

        context 'when the creator has custom notifications disabled' do
          it 'notifies nobody' do
            pipeline = create_pipeline(u_custom_notification_disabled, :success)
            notification.pipeline_finished(pipeline)
            expect_no_delivery_jobs
          end
        end

        context 'when the creator has custom notifications enabled' do
          let(:pipeline) { create_pipeline(u_custom_notification_enabled, :success) }

          it 'emails only the creator' do
            expect do
              notification.pipeline_finished(pipeline)
            end.to have_only_enqueued_mail_with_args(Notify, :pipeline_success_email, [a_kind_of(Ci::Pipeline), u_custom_notification_enabled.email])
          end

          it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
            let(:notification_target)  { pipeline }
            let(:notification_trigger) { notification.pipeline_finished(pipeline) }
          end

          context 'when the creator has group notification email set' do
            let(:group_notification_email) { 'user+group@example.com' }

            before do
              group = create(:group)

              project.update!(group: group)

              create(:email, :confirmed, user: u_custom_notification_enabled, email: group_notification_email)
              create(:notification_setting, user: u_custom_notification_enabled, source: group, notification_email: group_notification_email)
            end

            it 'sends to group notification email' do
              expect do
                notification.pipeline_finished(pipeline)
              end.to have_enqueued_mail(Notify, :pipeline_success_email).with(a_kind_of(Ci::Pipeline), group_notification_email)
            end
          end
        end
      end

      context 'with a failed pipeline' do
        context 'when the creator has no custom notification set' do
          let(:pipeline) { create_pipeline(u_member, :failed) }

          it 'emails only the creator' do
            expect do
              notification.pipeline_finished(pipeline)
            end.to have_only_enqueued_mail_with_args(Notify, :pipeline_failed_email, [a_kind_of(Ci::Pipeline), u_member.email])
          end

          it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
            let(:notification_target)  { pipeline }
            let(:notification_trigger) { notification.pipeline_finished(pipeline) }
          end

          context 'when the creator has group notification email set' do
            let(:group_notification_email) { 'user+group@example.com' }

            before do
              group = create(:group)

              project.update!(group: group)
              create(:email, :confirmed, user: u_member, email: group_notification_email)
              create(:notification_setting, user: u_member, source: group, notification_email: group_notification_email)
            end

            it 'sends to group notification email' do
              expect do
                notification.pipeline_finished(pipeline)
              end.to have_enqueued_mail(Notify, :pipeline_failed_email).with(a_kind_of(Ci::Pipeline), group_notification_email)
            end
          end
        end

        context 'when the creator has watch set' do
          it 'emails only the creator' do
            pipeline = create_pipeline(u_watcher, :failed)
            expect do
              notification.pipeline_finished(pipeline)
            end.to have_only_enqueued_mail_with_args(Notify, :pipeline_failed_email, [a_kind_of(Ci::Pipeline), u_watcher.email])
          end
        end

        context 'when the creator has custom notifications, but without any set' do
          it 'emails only the creator' do
            pipeline = create_pipeline(u_custom_notification_unset, :failed)
            expect do
              notification.pipeline_finished(pipeline)
            end.to have_only_enqueued_mail_with_args(Notify, :pipeline_failed_email, [a_kind_of(Ci::Pipeline), u_custom_notification_unset.email])
          end
        end

        context 'when the creator has custom notifications disabled' do
          it 'notifies nobody' do
            pipeline = create_pipeline(u_custom_notification_disabled, :failed)
            notification.pipeline_finished(pipeline)
            expect_no_delivery_jobs
          end
        end

        context 'when the creator has custom notifications set' do
          it 'emails only the creator' do
            pipeline = create_pipeline(u_custom_notification_enabled, :failed)
            expect do
              notification.pipeline_finished(pipeline)
            end.to have_only_enqueued_mail_with_args(Notify, :pipeline_failed_email, [a_kind_of(Ci::Pipeline), u_custom_notification_enabled.email])
          end
        end

        context 'when the creator has no read_build access' do
          it 'does not send emails', :sidekiq_inline do
            pipeline = create_pipeline(u_member, :failed)
            project.update!(public_builds: false)
            project.team.truncate
            notification.pipeline_finished(pipeline)
            expect_no_delivery_jobs
          end
        end
      end

      context 'with a fixed pipeline' do
        let(:ref_status) { 'fixed' }

        context 'when the creator has no custom notification set' do
          let(:pipeline) { create_pipeline(u_member, :success) }

          it 'emails only the creator' do
            expect do
              notification.pipeline_finished(pipeline, ref_status: ref_status)
            end.to have_only_enqueued_mail_with_args(Notify, :pipeline_fixed_email, [a_kind_of(Ci::Pipeline), u_member.email])
          end

          it_behaves_like 'project emails are disabled', check_delivery_jobs_queue: true do
            let(:notification_target)  { pipeline }
            let(:notification_trigger) { notification.pipeline_finished(pipeline, ref_status: ref_status) }
          end

          context 'when the creator has group notification email set' do
            let(:group_notification_email) { 'user+group@example.com' }

            before do
              group = create(:group)

              project.update!(group: group)
              create(:email, :confirmed, user: u_member, email: group_notification_email)
              create(:notification_setting, user: u_member, source: group, notification_email: group_notification_email)
            end

            it 'sends to group notification email' do
              expect do
                notification.pipeline_finished(pipeline, ref_status: ref_status)
              end.to have_enqueued_mail(Notify, :pipeline_fixed_email).with(a_kind_of(Ci::Pipeline), group_notification_email)
            end
          end
        end

        context 'when the creator has watch set' do
          it 'emails only the creator' do
            pipeline = create_pipeline(u_watcher, :success)
            expect do
              notification.pipeline_finished(pipeline, ref_status: ref_status)
            end.to have_only_enqueued_mail_with_args(Notify, :pipeline_fixed_email, [a_kind_of(Ci::Pipeline), u_watcher.email])
          end
        end

        context 'when the creator has custom notifications, but without any set' do
          it 'emails only the creator' do
            pipeline = create_pipeline(u_custom_notification_unset, :success)
            expect do
              notification.pipeline_finished(pipeline, ref_status: ref_status)
            end.to have_only_enqueued_mail_with_args(Notify, :pipeline_fixed_email, [a_kind_of(Ci::Pipeline), u_custom_notification_unset.email])
          end
        end

        context 'when the creator has custom notifications disabled' do
          it 'notifies nobody' do
            pipeline = create_pipeline(u_custom_notification_disabled, :success)
            notification.pipeline_finished(pipeline, ref_status: ref_status)
            expect_no_delivery_jobs
          end
        end

        context 'when the creator has custom notifications set' do
          it 'emails only the creator' do
            pipeline = create_pipeline(u_custom_notification_enabled, :success)
            expect do
              notification.pipeline_finished(pipeline, ref_status: ref_status)
            end.to have_only_enqueued_mail_with_args(Notify, :pipeline_fixed_email, [a_kind_of(Ci::Pipeline), u_custom_notification_enabled.email])
          end
        end
      end

      context 'when pipeline is associated with a merge request' do
        let_it_be(:mr_author) { create(:user) }
        let_it_be(:merge_user) { create(:user) }
        let_it_be(:third_party) { create(:user) }

        before_all do
          project.add_maintainer(mr_author)
          project.add_maintainer(merge_user)
          project.add_maintainer(third_party)
        end

        context 'with a failed pipeline created by someone other than the author or merger' do
          let(:pipeline) { create_pipeline(third_party, :failed) }

          context 'when pipeline is the head pipeline of an MR without auto merge' do
            let!(:merge_request) do
              create(:merge_request,
                source_project: project,
                source_branch: 'master',
                author: mr_author,
                head_pipeline: pipeline)
            end

            it 'emails only the pipeline creator' do
              expect do
                notification.pipeline_finished(pipeline)
              end.to have_only_enqueued_mail_with_args(
                Notify, :pipeline_failed_email,
                [a_kind_of(Ci::Pipeline), third_party.email]
              )
            end
          end

          context 'when pipeline is the head pipeline of an MR with auto merge enabled' do
            let!(:merge_request) do
              create(:merge_request,
                source_project: project,
                source_branch: 'master',
                author: mr_author,
                auto_merge_enabled: true,
                merge_user: merge_user,
                head_pipeline: pipeline)
            end

            it 'emails the pipeline creator, MR author, and merge user' do
              expect do
                notification.pipeline_finished(pipeline)
              end.to have_only_enqueued_mail_with_args(
                Notify, :pipeline_failed_email,
                [a_kind_of(Ci::Pipeline), third_party.email],
                [a_kind_of(Ci::Pipeline), mr_author.email],
                [a_kind_of(Ci::Pipeline), merge_user.email]
              )
            end

            context 'when MR author is a bot' do
              let_it_be(:bot_author) { create(:user, :project_bot) }
              let!(:merge_request) do
                create(:merge_request,
                  source_project: project,
                  source_branch: 'master',
                  author: bot_author,
                  auto_merge_enabled: true,
                  merge_user: merge_user,
                  head_pipeline: pipeline)
              end

              before_all do
                project.add_maintainer(bot_author)
              end

              it 'skips the bot author' do
                expect do
                  notification.pipeline_finished(pipeline)
                end.to have_only_enqueued_mail_with_args(
                  Notify, :pipeline_failed_email,
                  [a_kind_of(Ci::Pipeline), third_party.email],
                  [a_kind_of(Ci::Pipeline), merge_user.email]
                )
              end
            end

            context 'when merge user is a bot' do
              let_it_be(:bot_merge_user) { create(:user, :project_bot) }
              let!(:merge_request) do
                create(:merge_request,
                  source_project: project,
                  source_branch: 'master',
                  author: mr_author,
                  auto_merge_enabled: true,
                  merge_user: bot_merge_user,
                  head_pipeline: pipeline)
              end

              before_all do
                project.add_maintainer(bot_merge_user)
              end

              it 'skips the bot merge user' do
                expect do
                  notification.pipeline_finished(pipeline)
                end.to have_only_enqueued_mail_with_args(
                  Notify, :pipeline_failed_email,
                  [a_kind_of(Ci::Pipeline), third_party.email],
                  [a_kind_of(Ci::Pipeline), mr_author.email]
                )
              end
            end
          end
        end

        context 'with a failed pipeline created by the MR author' do
          let(:pipeline) { create_pipeline(mr_author, :failed) }
          let!(:merge_request) do
            create(:merge_request,
              source_project: project,
              source_branch: 'master',
              author: mr_author,
              auto_merge_enabled: true,
              merge_user: merge_user,
              head_pipeline: pipeline)
          end

          it 'emails only the MR author, not the merge user' do
            expect do
              notification.pipeline_finished(pipeline)
            end.to have_only_enqueued_mail_with_args(
              Notify, :pipeline_failed_email,
              [a_kind_of(Ci::Pipeline), mr_author.email]
            )
          end
        end

        context 'with a failed pipeline created by the merge user' do
          let(:pipeline) { create_pipeline(merge_user, :failed) }
          let!(:merge_request) do
            create(:merge_request,
              source_project: project,
              source_branch: 'master',
              author: mr_author,
              auto_merge_enabled: true,
              merge_user: merge_user,
              head_pipeline: pipeline)
          end

          it 'emails only the merge user, not the MR author' do
            expect do
              notification.pipeline_finished(pipeline)
            end.to have_only_enqueued_mail_with_args(
              Notify, :pipeline_failed_email,
              [a_kind_of(Ci::Pipeline), merge_user.email]
            )
          end
        end

        context 'with a successful pipeline created by someone other than the author or merger' do
          let(:pipeline) { create_pipeline(third_party, :success) }

          context 'when pipeline is the head pipeline of an MR with auto merge enabled' do
            let!(:merge_request) do
              create(:merge_request,
                source_project: project,
                source_branch: 'master',
                author: mr_author,
                auto_merge_enabled: true,
                merge_user: merge_user,
                head_pipeline: pipeline)
            end

            it 'does not email the MR author or merge user' do
              create_notification_setting(mr_author, project, :custom)
              create_notification_setting(merge_user, project, :custom)
              update_custom_notification(:success_pipeline, mr_author, resource: project)
              update_custom_notification(:success_pipeline, merge_user, resource: project)

              expect do
                notification.pipeline_finished(pipeline)
              end.not_to have_enqueued_mail(Notify, :pipeline_success_email)
                .with(a_kind_of(Ci::Pipeline), mr_author.email)
              expect do
                notification.pipeline_finished(pipeline)
              end.not_to have_enqueued_mail(Notify, :pipeline_success_email)
                .with(a_kind_of(Ci::Pipeline), merge_user.email)
            end
          end
        end
      end
    end
  end
end
