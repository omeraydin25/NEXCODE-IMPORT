# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeRequests::UpdateService, :mailer, :request_store, feature_category: :code_review_workflow do
  include ProjectForksHelper

  let_it_be_with_refind(:user) { create(:user) }
  let_it_be_with_refind(:user2) { create(:user) }
  let_it_be_with_refind(:user3) { create(:user) }
  let_it_be_with_refind(:project) do
    create(:project, :repository, maintainers: user, developers: [user2, user3])
  end

  let(:label) { create(:label, project: project) }
  let(:label2) { create(:label) }
  let(:current_user) { user }
  let(:duo_code_review_bot) { Users::Internal.in_organization(project.organization_id).duo_code_review_bot }

  let(:merge_request) do
    create(
      :merge_request,
      :simple,
      title: 'Old title',
      description: "FYI #{user2.to_reference}",
      assignee_id: user3.id,
      source_project: project,
      author: create(:user)
    )
  end

  describe '#execute' do
    it_behaves_like 'existing issuable with scoped labels' do
      let(:issuable) { merge_request }
      let(:parent) { project }
    end

    context 'when MR is merged' do
      let(:issuable) { create(:merge_request, :simple, :merged, source_project: project) }
      let(:parent) { project }

      it_behaves_like 'merged MR with scoped labels and lock_on_merge'

      context 'when feature flag is disabled' do
        before do
          stub_feature_flags(enforce_locked_labels_on_merge: false)
        end

        it_behaves_like 'existing issuable with scoped labels'
      end
    end

    it_behaves_like 'service with multiple reviewers' do
      let(:opts) { {} }
      let(:execute) { update_merge_request(opts) }
    end

    def update_merge_request(opts)
      described_class.new(project: project, current_user: current_user, params: opts).execute(merge_request)
    end

    it 'publishes updated event' do
      expect { update_merge_request(title: 'New title') }
        .to publish_event(::MergeRequests::UpdatedEvent).with(
          merge_request_id: merge_request.id
        )
    end

    context 'when an AI service account edits a merge request whose description has a quick action' do
      let_it_be(:current_user) { create(:user, :ai_service_account) }
      let(:pipeline_service) { instance_double(MergeRequests::CreatePipelineService, allowed?: true) }

      before_all do
        project.add_developer(current_user)
      end

      before do
        ::Gitlab::Auth::Identity.fabricate(current_user).link!(user)
        merge_request.update_column(:description, "x\n/run_pipeline")
        allow(MergeRequests::CreatePipelineService).to receive(:new).and_return(pipeline_service)
      end

      it 'updates the title without running the quick action', :aggregate_failures do
        expect(pipeline_service).not_to receive(:execute_async)

        expect { update_merge_request(title: 'New title') }.not_to raise_error
        expect(merge_request.reload.title).to eq('New title')
      end
    end

    context 'when code owners changes' do
      let_it_be(:code_owner) { create(:user) }

      before_all do
        project.add_maintainer(code_owner)
      end

      before do
        allow(merge_request).to receive(:code_owners).and_return([], [code_owner])
      end

      it 'does not create any todos' do
        expect do
          update_merge_request(title: 'New title')
        end.not_to change { Todo.count }
      end

      it 'does not send any emails' do
        expect do
          update_merge_request(title: 'New title')
        end.not_to change { ActionMailer::Base.deliveries.count }
      end
    end

    context 'when approvals_before_merge changes' do
      using RSpec::Parameterized::TableSyntax

      where(:project_value, :mr_before_value, :mr_after_value, :result) do
        3 | 4   | 5   | 5
        3 | 4   | nil | 3
        3 | nil | 5   | 5
      end

      with_them do
        let(:project) do
          create(:project, :repository, approvals_before_merge: project_value,
            maintainers: user, developers: [user2, user3])
        end

        it "does not update" do
          merge_request.update!(approvals_before_merge: mr_before_value)
          rule = create(:approval_merge_request_rule, merge_request: merge_request)

          update_merge_request(approvals_before_merge: mr_after_value)

          expect(rule.reload.approvals_required).to eq(0)
        end
      end
    end

    context 'for override requested changes' do
      context 'for user can not merge' do
        let(:current_user) { merge_request.author }

        it 'does not update' do
          expect do
            update_merge_request(override_requested_changes: true)
          end.not_to change { merge_request.override_requested_changes? }
        end
      end

      it 'updates override_requested_changes' do
        expect do
          update_merge_request(override_requested_changes: true)
        end.to change { merge_request.override_requested_changes? }.from(false).to(true)
      end

      it 'calls SystemNoteService.override_requested_changes' do
        expect_next_instance_of(::SystemNotes::MergeRequestsService) do |service|
          expect(service).to receive(:override_requested_changes).with(true)
        end

        update_merge_request(override_requested_changes: true)
      end

      it 'publishes a OverrideRequestedChanges state event' do
        expect do
          update_merge_request(override_requested_changes: true)
        end.to publish_event(MergeRequests::OverrideRequestedChangesStateEvent).with({
          current_user_id: current_user.id,
          merge_request_id: merge_request.id
        })
      end

      it_behaves_like 'triggers GraphQL subscription mergeRequestMergeStatusUpdated' do
        let(:action) { update_merge_request(override_requested_changes: true) }
      end

      context 'when GitLab Duo requested changes' do
        before do
          stub_licensed_features(audit_events: true)
          create(:merge_request_requested_changes, merge_request: merge_request, project: project,
            user: duo_code_review_bot)
        end

        it 'records an audit event authored by the user' do
          expect { update_merge_request(override_requested_changes: true) }
            .to change { AuditEvents::ProjectAuditEvent.count }.by(1)
          expect(AuditEvents::ProjectAuditEvent.order(:id).last).to have_attributes(
            author_id: current_user.id,
            details: include(event_name: 'duo_code_review_requested_changes_overridden')
          )
        end

        it 'does not record an audit event when the override is removed' do
          merge_request.update!(override_requested_changes: true)

          expect { update_merge_request(override_requested_changes: false) }
            .not_to change { AuditEvents::ProjectAuditEvent.count }
        end

        it 'still publishes the state event when the audit event fails' do
          error = ActiveRecord::StatementInvalid.new('audit failed')
          allow(::Gitlab::Audit::Auditor).to receive(:audit).and_raise(error)
          expect(::Gitlab::ErrorTracking).to receive(:track_exception)
            .with(error, merge_request_id: merge_request.id)

          expect { update_merge_request(override_requested_changes: true) }
            .to publish_event(MergeRequests::OverrideRequestedChangesStateEvent)
        end
      end

      it 'does not record an audit event when only a user requested changes' do
        stub_licensed_features(audit_events: true)
        create(:merge_request_requested_changes, merge_request: merge_request, project: project, user: user2)

        expect { update_merge_request(override_requested_changes: true) }
          .not_to change { AuditEvents::ProjectAuditEvent.count }
      end
    end

    context 'merge' do
      # Merging writes to the git repository, which the database rollback does not undo.
      let(:project) { create(:project, :repository, maintainers: user, developers: [user2, user3]) }
      let(:opts) { { merge: merge_request.diff_head_sha } }
      let(:updated_merge_request) { MergeRequest.find(merge_request.id) }

      context 'when not approved' do
        before do
          merge_request.update!(approvals_before_merge: 1)

          perform_enqueued_jobs do
            update_merge_request(opts)
          end
        end

        it 'is valid and remains open', :aggregate_failures do
          expect(updated_merge_request).to be_valid
          expect(updated_merge_request.state).to eq('opened')
        end
      end

      context 'when approved' do
        before do
          merge_request.update!(approvals_before_merge: 1)
          merge_request.approvals.create!(user: user)

          perform_enqueued_jobs do
            update_merge_request(opts)
          end
        end

        it { expect(updated_merge_request).to be_valid }

        it 'is in the "merge" state', :sidekiq_might_not_need_inline do
          expect(updated_merge_request.state).to eq('merged')
        end
      end
    end

    context 'updating target_branch' do
      let_it_be(:existing_approver) { create(:user) }
      let_it_be(:new_approver) { create(:user) }

      before_all do
        project.add_developer(existing_approver)
        project.add_developer(new_approver)
      end

      before do
        perform_enqueued_jobs

        merge_request.approvals.create!(user_id: existing_approver.id, patch_id_sha: merge_request.current_patch_id_sha)
      end

      shared_examples 'reset all approvals' do
        it 'resets approvals when target_branch is changed' do
          update_merge_request(target_branch: 'video')

          expect(merge_request.reload.approvals).to be_empty
        end

        it 'does not publish MergeRequests::ApprovalsResetEvent' do
          expect { update_merge_request(target_branch: 'video') }
            .not_to publish_event(MergeRequests::ApprovalsResetEvent)
        end
      end

      context 'when reset_approvals_on_push is set to true' do
        before do
          merge_request.target_project.update!(reset_approvals_on_push: true)
        end

        it_behaves_like 'reset all approvals'
      end

      context 'when selective_code_owner_removals is set to true' do
        before do
          merge_request.target_project.update!(
            reset_approvals_on_push: false,
            project_setting_attributes: { selective_code_owner_removals: true }
          )
        end

        it_behaves_like 'reset all approvals'
      end

      it_behaves_like 'audits security policy branch bypass' do
        before do
          merge_request.update!(target_branch: 'master')
        end

        let(:execute) { update_merge_request(target_branch: 'main') }
      end
    end

    context 'when the target branch changes on a DAP Software Factory project' do
      let_it_be_with_reload(:project) do
        create(:project, :repository, :in_group, maintainers: user, developers: [user2, user3])
      end

      before do
        stub_licensed_features(ai_catalog: true)
        stub_feature_flags(dap_software_factory: project)
      end

      it 'schedules a validation when the merge request stops targeting the default branch' do
        expect(Ai::DapFactory::ValidateMergeRequestWorker).to receive(:perform_async).with(merge_request.id)

        update_merge_request(target_branch: 'video')
      end

      it 'schedules a validation when the merge request starts targeting the default branch' do
        merge_request.update!(target_branch: 'video')

        expect(Ai::DapFactory::ValidateMergeRequestWorker).to receive(:perform_async).with(merge_request.id)

        update_merge_request(target_branch: 'master')
      end

      it 'does not schedule a validation when neither branch is the default branch' do
        merge_request.update!(target_branch: 'video')

        expect(Ai::DapFactory::ValidateMergeRequestWorker).not_to receive(:perform_async)

        update_merge_request(target_branch: 'markdown')
      end

      it 'does not schedule a validation when the target branch does not change' do
        expect(Ai::DapFactory::ValidateMergeRequestWorker).not_to receive(:perform_async)

        update_merge_request(title: 'New title')
      end

      context 'when the Software Factory is off for the project' do
        before do
          stub_feature_flags(dap_software_factory: false)
        end

        it 'does not schedule a validation' do
          expect(Ai::DapFactory::ValidateMergeRequestWorker).not_to receive(:perform_async)

          update_merge_request(target_branch: 'video')
        end
      end

      context 'when Duo features are disabled for the project' do
        before do
          project.project_setting.update!(duo_features_enabled: false)
        end

        it 'does not schedule a validation' do
          expect(Ai::DapFactory::ValidateMergeRequestWorker).not_to receive(:perform_async)

          update_merge_request(target_branch: 'video')
        end
      end
    end

    context 'updating blocking merge requests' do
      it 'delegates to MergeRequests::UpdateBlocksService' do
        expect(MergeRequests::UpdateBlocksService)
          .to receive(:extract_params!)
          .and_return(:extracted_params)

        expect_next_instance_of(MergeRequests::UpdateBlocksService) do |service|
          expect(service.merge_request).to eq(merge_request)
          expect(service.current_user).to eq(user)
          expect(service.params).to eq(:extracted_params)

          expect(service).to receive(:execute)
        end

        update_merge_request({})
      end
    end

    context 'reset_approval_rules_to_defaults param' do
      let!(:existing_any_rule) { create(:any_approver_rule, merge_request: merge_request) }
      let!(:existing_rule) { create(:approval_merge_request_rule, merge_request: merge_request) }
      let(:rules) { merge_request.reload.approval_rules }

      shared_examples_for 'undeletable existing approval rules' do
        it 'does not delete existing approval rules' do
          aggregate_failures do
            expect(rules).not_to be_empty
            expect(rules).to include(existing_any_rule)
            expect(rules).to include(existing_rule)
          end
        end
      end

      context 'when approval rules can be overridden' do
        before do
          merge_request.project.update!(disable_overriding_approvers_per_merge_request: false)
        end

        context 'when not set' do
          before do
            update_merge_request({})
          end

          it_behaves_like 'undeletable existing approval rules'
        end

        context 'when set to false' do
          before do
            update_merge_request(reset_approval_rules_to_defaults: false)
          end

          it_behaves_like 'undeletable existing approval rules'
        end

        context 'when set to true' do
          context 'and approval_rules_attributes param is not set' do
            context 'when MR is not merged' do
              before do
                update_merge_request(reset_approval_rules_to_defaults: true)
              end

              it 'deletes existing approval rules' do
                expect(rules).to be_empty
              end
            end

            context 'when the user cannot update approvers' do
              # The author could edit approval rules while they were a Developer, but they
              # have since been demoted and must no longer be able to reset the rules a
              # Maintainer added to their merge request.
              let(:project) { create(:project, :repository, maintainers: user, developers: [user2, user3]) }
              let(:current_user) { merge_request.author }

              before do
                project.add_reporter(current_user)

                update_merge_request(reset_approval_rules_to_defaults: true)
              end

              it 'does not allow the user to update approvers' do
                expect(Ability.allowed?(current_user, :update_approvers, merge_request)).to be(false)
              end

              it_behaves_like 'undeletable existing approval rules'
            end

            context 'when an assignee who is not the author cannot update approvers' do
              # `:update_merge_request` is enabled for any assignee who can read the merge
              # request, so being able to edit the merge request must not be enough on its
              # own to reset the rules a Maintainer added.
              let(:project) { create(:project, :public, :repository, maintainers: user, developers: [user2, user3]) }
              let(:guest) { create(:user, guest_of: project) }
              let(:current_user) { guest }

              before do
                merge_request.assignees = [guest]

                update_merge_request(reset_approval_rules_to_defaults: true)
              end

              it 'allows the user to update the merge request but not the approvers' do
                aggregate_failures do
                  expect(Ability.allowed?(current_user, :update_merge_request, merge_request)).to be(true)
                  expect(Ability.allowed?(current_user, :update_approvers, merge_request)).to be(false)
                end
              end

              it_behaves_like 'undeletable existing approval rules'
            end

            context 'when MR is merged' do
              let(:merge_request) { create(:merge_request) }

              before do
                merge_request.mark_as_merged!

                update_merge_request(reset_approval_rules_to_defaults: true)
              end

              it_behaves_like 'undeletable existing approval rules'
            end
          end

          context 'and approval_rules_attributes param is set' do
            context 'when MR is not merged' do
              before do
                update_merge_request(
                  reset_approval_rules_to_defaults: true,
                  approval_rules_attributes: [{ name: 'New Rule', approvals_required: 1 }]
                )
              end

              it 'deletes existing approval rules and creates new one' do
                aggregate_failures do
                  expect(rules.size).to eq(1)
                  expect(rules).not_to include(existing_any_rule)
                  expect(rules).not_to include(existing_rule)
                end
              end
            end

            context 'when MR is merged' do
              let(:merge_request) { create(:merge_request) }

              before do
                merge_request.mark_as_merged!

                update_merge_request(
                  reset_approval_rules_to_defaults: true,
                  approval_rules_attributes: [{ name: 'New Rule', approvals_required: 1 }]
                )
              end

              it_behaves_like 'undeletable existing approval rules'
            end
          end
        end
      end

      context 'when approval rules cannot be overridden' do
        before do
          merge_request.project.update!(disable_overriding_approvers_per_merge_request: true)
          update_merge_request(reset_approval_rules_to_defaults: true)
        end

        it_behaves_like 'undeletable existing approval rules'
      end
    end

    context 'when called inside an ActiveRecord transaction' do
      it 'does not attempt to update code owner approval rules' do
        expect(::MergeRequests::SyncCodeOwnerApprovalRulesWorker).not_to receive(:perform_async)

        update_merge_request(title: 'Title')
      end
    end

    context 'updating reviewer_ids' do
      it 'updates the tracking when user ids are valid' do
        expect(Gitlab::UsageDataCounters::MergeRequestActivityUniqueCounter)
          .to receive(:track_users_review_requested)
          .with(users: match_array([user, user2]))

        update_merge_request(reviewer_ids: [user.id, user2.id])
      end

      context 'with the ai suggested reviewers subscription' do
        it 'does not trigger when the recommend reviewers flow is unavailable' do
          expect(::GraphqlTriggers).not_to receive(:merge_request_ai_suggested_reviewers_updated)

          update_merge_request(reviewer_ids: [user.id])
        end

        it 'triggers when the recommend reviewers flow is available' do
          allow(::Gitlab::Duo::RecommendReviewers).to receive(:available?).with(merge_request.project).and_return(true)

          expect(::GraphqlTriggers).to receive(:merge_request_ai_suggested_reviewers_updated).with(merge_request)

          update_merge_request(reviewer_ids: [user.id])
        end
      end

      context 'with ai suggested reviewers tracking' do
        before do
          create(:ai_suggested_reviewer, merge_request: merge_request, user: user)
          create(:ai_suggested_reviewer, merge_request: merge_request, user: user3)
          merge_request.update!(reviewers: [user])
          allow(::Gitlab::Duo::RecommendReviewers).to receive(:available?).with(merge_request.project).and_return(true)
        end

        it 'tracks only the suggested users newly added as reviewers' do
          expect { update_merge_request(reviewer_ids: [user.id, user2.id, user3.id]) }
            .to trigger_internal_events('assign_duo_suggested_reviewer')
            .with(
              user: current_user,
              project: project,
              additional_properties: { property: merge_request.id.to_s, value: 1 }
            )
            .and increment_usage_metrics(
              'counts.count_total_assign_duo_suggested_reviewer',
              'counts.count_total_assign_duo_suggested_reviewer_monthly',
              'counts.count_total_assign_duo_suggested_reviewer_weekly',
              'sums.sum_total_assign_duo_suggested_reviewer',
              'sums.sum_total_assign_duo_suggested_reviewer_monthly',
              'sums.sum_total_assign_duo_suggested_reviewer_weekly',
              'redis_hll_counters.count_distinct_property_from_assign_duo_suggested_reviewer_monthly',
              'redis_hll_counters.count_distinct_property_from_assign_duo_suggested_reviewer_weekly'
            )
        end

        it 'does not track when no suggested user is added' do
          expect { update_merge_request(reviewer_ids: [user2.id]) }
            .not_to trigger_internal_events('assign_duo_suggested_reviewer')
        end

        it 'does not track when the recommend reviewers flow is unavailable' do
          allow(::Gitlab::Duo::RecommendReviewers).to receive(:available?).with(merge_request.project).and_return(false)

          expect { update_merge_request(reviewer_ids: [user3.id]) }
            .not_to trigger_internal_events('assign_duo_suggested_reviewer')
        end
      end

      it 'sets reviewer state as requested changes if user has previously requested changes' do
        create(:merge_request_requested_changes, merge_request: merge_request, project: merge_request.project,
          user: user)

        update_merge_request(reviewer_ids: [user.id, user2.id])

        expect(merge_request.find_reviewer(user)).to be_requested_changes
        expect(merge_request.find_reviewer(user2)).to be_unreviewed
      end

      context 'when assigning Duo Code Review bot as a reviewer' do
        shared_examples_for 'does not start automatic code review' do
          it 'does not start automatic code review' do
            expect(::Llm::ReviewMergeRequestService).not_to receive(:new)

            update_merge_request(reviewer_ids: [duo_code_review_bot.id])
          end
        end

        shared_examples_for 'starts automatic code review' do
          it 'starts automatic code review' do
            expect_next_instance_of(::Llm::ReviewMergeRequestService, current_user, merge_request) do |svc|
              expect(svc).to receive(:execute)
            end

            update_merge_request(reviewer_ids: [duo_code_review_bot.id])
          end
        end

        let(:persisted) { true }
        let(:empty) { false }
        let(:ai_review_allowed) { true }

        before do
          allow(merge_request.merge_request_diff).to receive_messages(
            persisted?: persisted,
            empty?: empty
          )

          allow(::Gitlab::Duo::CodeReview).to receive(:allowed_for_merge_request?)
            .with(user: current_user, merge_request: merge_request)
            .and_return(ai_review_allowed)
        end

        context 'when AI review feature is not allowed' do
          let(:ai_review_allowed) { false }

          include_examples 'does not start automatic code review'
        end

        context 'when the merge request is merged' do
          before do
            merge_request.mark_as_merged!
          end

          include_examples 'does not start automatic code review'
        end

        context 'when the merge request is closed' do
          before do
            merge_request.close!
          end

          include_examples 'does not start automatic code review'
        end

        context 'when the merge_request_diff is not persisted yet' do
          let(:persisted) { false }

          include_examples 'does not start automatic code review'
        end

        context 'when merge_request_diff is empty' do
          let(:empty) { true }

          include_examples 'does not start automatic code review'
        end

        context 'when the merge_request_diff is persisted' do
          include_examples 'starts automatic code review'
        end

        context 'when the params carry a Duo Code Review level' do
          before do
            stub_application_setting(instance_level_ai_beta_features_enabled: true)
            allow(::Gitlab::Duo::CodeReview).to receive(:dap?).and_return(true)
          end

          it 'enqueues the review with that level' do
            expect(::Ai::DuoWorkflows::CodeReview::StartReviewWorker)
              .to receive(:perform_async).with(merge_request.id, current_user.id, nil, 'lite')

            update_merge_request(reviewer_ids: [duo_code_review_bot.id], duo_code_review_level: 'lite')
          end

          context 'when the duo_code_review_standard_flow feature flag is disabled' do
            before do
              stub_feature_flags(duo_code_review_standard_flow: false)
            end

            it 'enqueues the review without a level' do
              expect(::Ai::DuoWorkflows::CodeReview::StartReviewWorker)
                .to receive(:perform_async).with(merge_request.id, current_user.id)

              update_merge_request(reviewer_ids: [duo_code_review_bot.id], duo_code_review_level: 'lite')
            end
          end
        end

        # Regression test for https://gitlab.com/gitlab-org/gitlab/-/work_items/612038: the
        # scoped user answers true to composite? while linked?, keyed on the primary, is false.
        context 'when the requester carries a composite identity override (a flow re-request)' do
          let(:duo_add_on) { create(:gitlab_subscription_add_on, :duo_core) }
          let_it_be(:service_account) { create(:user, :ai_service_account) }

          before_all do
            # Ability#with_composite_identity_check re-runs the check as the primary, so the
            # service account has to hold the permission too, as it does in a real project.
            project.add_developer(service_account)
          end

          before do
            project.project_setting.update!(duo_features_enabled: true, duo_foundational_flows_enabled: true)
            create(:gitlab_subscription_add_on_purchase, :self_managed, add_on: duo_add_on)
            allow(::Gitlab::Duo::CodeReview).to receive(:dap?).and_return(true)

            # What resolve_composite_identity_user leaves behind: link under the service account,
            # override stamped on the scoped human.
            ::Gitlab::Auth::Identity.fabricate(service_account)
              .link!(current_user, context: :authentication)
            current_user.composite_identity_enforced!
          end

          it 'resolves an actor, enqueues the review for the scoped human, and does not report ' \
            'a billing failure', :aggregate_failures do
            expect(::Ai::DuoWorkflows::CodeReview::StartReviewWorker)
              .to receive(:perform_async).with(merge_request.id, current_user.id)
            expect(::Gitlab::AppLogger).not_to receive(:info)
              .with(hash_including(message: a_string_matching(/no billable human/)))

            update_merge_request(reviewer_ids: [duo_code_review_bot.id])
          end

          context 'when the request carries the workflow id of the flow' do
            let(:parent_workflow) { create(:duo_workflows_workflow, project: project, user: user) }

            let(:duo_workflow_id) { parent_workflow.id.to_s }

            def update_merge_request(opts)
              ::Gitlab::ApplicationContext.with_context(duo_workflow_id: duo_workflow_id) { super }
            end

            before do
              allow(Ability).to receive(:allowed?).and_call_original
              allow(Ability).to receive(:allowed?)
                .with(current_user, :update_duo_workflow, parent_workflow).and_return(true)
            end

            it 'enqueues the review with the flow as its parent' do
              expect(::Ai::DuoWorkflows::CodeReview::StartReviewWorker)
                .to receive(:perform_async).with(merge_request.id, current_user.id, parent_workflow.id)

              update_merge_request(reviewer_ids: [duo_code_review_bot.id])
            end

            context 'when the user may not update the workflow' do
              let(:duo_workflow_id) { create(:duo_workflows_workflow, project: project).id.to_s }

              it 'enqueues the review without a parent' do
                expect(::Ai::DuoWorkflows::CodeReview::StartReviewWorker)
                  .to receive(:perform_async).with(merge_request.id, current_user.id)

                update_merge_request(reviewer_ids: [duo_code_review_bot.id])
              end
            end

            context 'when ai_flow_trigger_chaining is disabled' do
              before do
                stub_feature_flags(ai_flow_trigger_chaining: false)
              end

              it 'enqueues the review without a parent' do
                expect(::Ai::DuoWorkflows::CodeReview::StartReviewWorker)
                  .to receive(:perform_async).with(merge_request.id, current_user.id)

                update_merge_request(reviewer_ids: [duo_code_review_bot.id])
              end
            end

            context 'when duo_code_review_clean_identity_start is disabled' do
              before do
                stub_feature_flags(duo_code_review_clean_identity_start: false)
              end

              it 'starts the review with the flow as its parent' do
                expect(::Ai::DuoWorkflows::CodeReview::ReviewMergeRequestService).to receive(:new)
                  .with(user: current_user, merge_request: merge_request, parent_workflow: parent_workflow, level: nil)
                  .and_return(instance_double(::Ai::DuoWorkflows::CodeReview::ReviewMergeRequestService,
                    execute: nil))

                update_merge_request(reviewer_ids: [duo_code_review_bot.id])
              end
            end
          end
        end
      end
    end

    describe '#schedule_policy_synchronization' do
      let_it_be_with_reload(:project) { create(:project, maintainers: user, developers: [user2, user3]) }
      let_it_be_with_reload(:merge_request) { create(:ee_merge_request, source_project: project) }
      let_it_be_with_reload(:protected_branch) { create(:protected_branch, project: project, name: 'feature-2') }
      let_it_be(:policy_configuration) { create(:security_orchestration_policy_configuration, project: project) }
      let_it_be(:scan_result_policy_read) do
        create(:scan_result_policy_read, :with_approval_policy_rule, project: project,
          security_orchestration_policy_configuration: policy_configuration)
      end

      let_it_be(:approval_policy_rule_project_link) do
        create(:approval_policy_rule_project_link, project: project,
          approval_policy_rule: scan_result_policy_read.approval_policy_rule)
      end

      let_it_be(:approval_project_rule) do
        create(
          :approval_project_rule,
          :scan_finding,
          project: project,
          scanners: %w[sast],
          security_orchestration_policy_configuration: policy_configuration,
          scan_result_policy_read: scan_result_policy_read,
          approval_policy_rule: scan_result_policy_read.approval_policy_rule,
          approvals_required: 1)
      end

      let_it_be(:other_approval_project_rule) do
        create(
          :approval_project_rule,
          :regular,
          project: project,
          approvals_required: 1)
      end

      let_it_be_with_reload(:approval_merge_request_rule) do
        create(
          :report_approver_rule,
          :scan_finding, merge_request: merge_request,
          approval_project_rule: approval_project_rule,
          scan_result_policy_read: scan_result_policy_read,
          approval_policy_rule: scan_result_policy_read.approval_policy_rule,
          approvals_required: 0)
      end

      let_it_be_with_reload(:other_approval_merge_request_rule) do
        create(
          :any_approver_rule,
          merge_request: merge_request,
          approval_project_rule: other_approval_project_rule,
          approvals_required: 0)
      end

      before do
        stub_licensed_features(security_orchestration_policies: true)
      end

      context 'with target branch change' do
        let(:opts) { { target_branch: 'feature-2' } }

        it 'does not reset security policy approval rules' do
          expect { update_merge_request(opts) }
            .not_to change { approval_merge_request_rule.reload.approvals_required }.from(0)
        end

        it 'does not reset other approval rules' do
          expect { update_merge_request(opts) }
            .not_to change { other_approval_merge_request_rule.reload.approvals_required }
                      .from(0)
        end

        it 'recreates violations' do
          expect { update_merge_request(opts) }
            .to change { Security::ScanResultPolicyViolation.count }
                  .from(0).to(1)
        end

        it 'schedules policy synchronization' do
          expect(merge_request).to receive(:schedule_policy_synchronization).and_call_original

          update_merge_request(opts)
        end
      end
    end

    describe '#notify_for_policy_violations' do
      let(:opts) { { target_branch: 'feature-2' } }

      subject(:execute) { update_merge_request(opts) }

      it 'enqueues Security::SyncPolicyViolationCommentWorker' do
        expect(Security::SyncPolicyViolationCommentWorker).to receive(:perform_async).with(merge_request.id)

        execute
      end

      context 'when target_branch is not changing' do
        let(:opts) { {} }

        it 'does not enqueue Security::SyncPolicyViolationCommentWorker' do
          expect(Security::SyncPolicyViolationCommentWorker).not_to receive(:perform_async)

          execute
        end
      end
    end

    describe "merge request webhooks" do
      let(:service) { described_class.new(project: project, current_user: user, params: opts) }

      let(:opts) do
        {
          title: 'New title',
          description: 'Also please fix',
          assignee_ids: [user.id],
          reviewer_ids: [],
          state_event: 'close',
          label_ids: [label.id],
          target_branch: 'target',
          force_remove_source_branch: '1',
          discussion_locked: true
        }
      end

      before do
        allow(service).to receive(:execute_hooks)

        perform_enqueued_jobs do
          service.execute(merge_request).reload
        end
      end

      it 'executes hooks with update action' do
        expect(service).to have_received(:execute_hooks)
          .with(
            merge_request,
            'update',
            old_associations: {
              approval_rules: [],
              labels: [],
              mentioned_users: [],
              assignees: [user3],
              closing_issues_ids: [],
              reviewers: [],
              reviewers_hook_attrs: [],
              target_branch: "master",
              milestone: nil,
              total_time_spent: 0,
              time_change: 0,
              description: "FYI #{user2.to_reference}"
            }
          )
      end
    end

    describe 'AutoMerge::TitleDescriptionUpdateEvent' do
      let(:has_jira_key) { true }
      let(:auto_merge_enabled) { true }
      let(:title_regex) { nil }
      let(:description) { title_regex }

      before do
        allow(merge_request).to receive(:has_jira_issue_keys?).and_return(has_jira_key)
        merge_request.update!(auto_merge_enabled: true, merge_user: user) if auto_merge_enabled
        project.update!(merge_request_title_regex_description: description, merge_request_title_regex: title_regex)
      end

      context 'when the description changes' do
        let(:update_params) { { description: 'New description' } }

        context 'when the MR has a jira key' do
          it_behaves_like 'it publishes the AutoMerge::TitleDescriptionUpdateEvent once'

          context 'when auto merge is not enabled' do
            let(:auto_merge_enabled) { false }

            it_behaves_like 'it does not publish the AutoMerge::TitleDescriptionUpdateEvent'
          end
        end

        context 'when the description or title does not have a jira key' do
          let(:has_jira_key) { false }

          it_behaves_like 'it does not publish the AutoMerge::TitleDescriptionUpdateEvent'
        end
      end

      context 'when the title changes' do
        let(:update_params) { { title: 'New title' } }

        context 'when the MR has a jira key' do
          context 'when project has no required regex' do
            let(:title_regex) { nil }

            it_behaves_like 'it publishes the AutoMerge::TitleDescriptionUpdateEvent once'

            context 'when auto merge is not enabled' do
              let(:auto_merge_enabled) { false }

              it_behaves_like 'it does not publish the AutoMerge::TitleDescriptionUpdateEvent'
            end
          end

          context 'when project has a required regex' do
            let(:title_regex) { 'test' }

            it_behaves_like 'it publishes the AutoMerge::TitleDescriptionUpdateEvent once'
          end
        end

        context 'when the MR does not have a jira key' do
          let(:has_jira_key) { false }

          context 'when the project has no required regex' do
            let(:title_regex) { nil }

            it_behaves_like 'it does not publish the AutoMerge::TitleDescriptionUpdateEvent'
          end

          context 'when project has a required regex' do
            let(:title_regex) { 'test' }

            it_behaves_like 'it publishes the AutoMerge::TitleDescriptionUpdateEvent once'

            context 'when auto merge is not enabled' do
              let(:auto_merge_enabled) { false }

              it_behaves_like 'it does not publish the AutoMerge::TitleDescriptionUpdateEvent'
            end
          end
        end
      end
    end

    describe 'Automatic Duo Code Review' do
      let(:ai_review_allowed) { true }
      let(:auto_duo_code_review) { true }
      let(:duo_enabled_project_setting) { true }
      let(:duo) { duo_code_review_bot }
      let(:old_title) { 'Draft: Awesome merge_request' }

      let(:merge_request) do
        create(
          :merge_request,
          :simple,
          title: old_title,
          description: "This is great",
          source_project: project,
          author: create(:user)
        )
      end

      before do
        allow(project).to receive(:auto_duo_code_review_enabled).and_return(auto_duo_code_review)
        allow(::Gitlab::Duo::CodeReview).to receive(:automatic_review_available?).with(project).and_return(true)
        allow(project.project_setting).to receive(:duo_features_enabled?).and_return(duo_enabled_project_setting)

        allow(::Gitlab::Duo::CodeReview).to receive(:allowed_for_merge_request?)
          .with(user: merge_request.author, merge_request: merge_request)
          .and_return(ai_review_allowed)
      end

      context 'when it became ready by wip_event the MR title changes' do
        # wip_event can be set either via UI or /ready quickaction
        let(:opts) { { wip_event: 'ready' } }

        it 'adds Duo as a reviewer' do
          update_merge_request(opts)

          expect(merge_request.reviewers).to eq [duo]
        end

        it 'publishes a DraftStateChangeEvent' do
          expected_data = {
            current_user_id: current_user.id,
            merge_request_id: merge_request.id
          }

          expect { update_merge_request(opts) }
            .to publish_event(MergeRequests::DraftStateChangeEvent).with(expected_data)
        end
      end

      context 'when it becomes ready by title change' do
        let(:opts) { { title: 'Awesome merge_request' } }

        it 'adds Duo as a reviewer' do
          update_merge_request(opts)

          expect(merge_request.reviewers).to eq [duo]
        end

        it 'publishes a DraftStateChangeEvent' do
          expected_data = {
            current_user_id: current_user.id,
            merge_request_id: merge_request.id
          }

          expect { update_merge_request(opts) }
            .to publish_event(MergeRequests::DraftStateChangeEvent).with(expected_data)
        end

        context 'when another reviewer exists' do
          before do
            merge_request.reviewers = [user]
          end

          it 'adds Duo as a reviewer' do
            update_merge_request(opts)

            expect(merge_request.reviewers).to match_array [user, duo]
          end
        end

        context 'when Duo Code Review feature is not allowed for the MR author' do
          let(:ai_review_allowed) { false }

          it 'does not add Duo as a reviewer' do
            update_merge_request(opts)

            expect(merge_request.reviewers).to be_empty
          end
        end

        context 'when reviewing a persisted non-empty diff' do
          before do
            allow(merge_request.merge_request_diff).to receive_messages(persisted?: true, empty?: false)
          end

          it 'bills the MR author, not the user triggering the ready state' do
            expect_next_instance_of(Llm::ReviewMergeRequestService, merge_request.author, merge_request) do |svc|
              expect(svc).to receive(:execute)
            end

            update_merge_request(opts)
          end

          context 'with DAP enabled' do
            before do
              allow(::Gitlab::Duo::CodeReview).to receive(:dap?).and_return(true)
              allow(Ability).to receive(:allowed?).and_call_original
              allow(Ability).to receive(:allowed?)
                .with(merge_request.author, :create_duo_workflow_for_ci, project).and_return(true)
            end

            it 'uses the MR author via DAP flow start, not the trigger user' do
              expect(Ai::DuoWorkflows::CodeReview::StartReviewWorker)
                .to receive(:perform_async).with(merge_request.id, merge_request.author.id)

              update_merge_request(opts)
            end

            context 'when a flow of the trigger user marks the merge request as ready' do
              let_it_be(:service_account) { create(:user, :ai_service_account) }
              let(:parent_workflow) { create(:duo_workflows_workflow, project: project, user: current_user) }

              def update_merge_request(opts)
                ::Gitlab::ApplicationContext.with_context(duo_workflow_id: parent_workflow.id.to_s) { super }
              end

              before_all do
                project.add_developer(service_account)
              end

              before do
                ::Gitlab::Auth::Identity.fabricate(service_account).link!(current_user, context: :authentication)
                current_user.composite_identity_enforced!

                allow(Ability).to receive(:allowed?)
                  .with(current_user, :update_duo_workflow, parent_workflow).and_return(true)
              end

              it 'starts the automatic review for the MR author without a parent' do
                expect(Ai::DuoWorkflows::CodeReview::StartReviewWorker)
                  .to receive(:perform_async).with(merge_request.id, merge_request.author.id)

                update_merge_request(opts)
              end
            end
          end
        end

        context 'when Auto Duo Code Review project setting is disabled' do
          let(:auto_duo_code_review) { false }

          it 'does not add Duo as a reviewer' do
            update_merge_request(opts)

            expect(merge_request.reviewers).to be_empty
          end

          it 'still publishes a DraftStateChangeEvent' do
            expected_data = {
              current_user_id: current_user.id,
              merge_request_id: merge_request.id
            }

            expect { update_merge_request(opts) }
              .to publish_event(MergeRequests::DraftStateChangeEvent).with(expected_data)
          end
        end
      end

      context 'when project setting disables duo' do
        let(:duo_enabled_project_setting) { false }

        before do
          allow(::Gitlab::Duo::CodeReview).to receive(:automatic_review_available?).with(project).and_return(false)
        end

        it 'does not add Duo as a reviewer' do
          update_merge_request({ title: 'Awesome merge_request' })

          expect(merge_request.reviewers).to be_empty
        end
      end

      context 'when it becomes draft' do
        let(:old_title) { 'Awesome merge_request' }
        let(:opts) { { title: 'Draft: Awesome merge_request' } }

        it 'does not add Duo as a reviewer' do
          update_merge_request(opts)

          expect(merge_request.reviewers).to be_empty
        end
      end

      context 'when title is not being changed' do
        let(:opts) { { description: 'This is awesome' } }

        it 'does not add Duo as a reviewer' do
          update_merge_request(opts)

          expect(merge_request.reviewers).to be_empty
        end
      end
    end

    describe 'Automatic Duo security review' do
      let(:author) { create(:user) }
      let_it_be(:security_reviewer) { create(:user, :service_account) }
      let(:flow_trigger) do
        instance_double(::Ai::FlowTrigger, service_account: security_reviewer, service_account_id: security_reviewer.id)
      end

      let(:worker) { ::Ai::FlowTriggers::AutomaticSecurityReviewWorker }
      let(:ready) { { title: 'Awesome merge_request' } }
      let(:merge_request) do
        create(:merge_request, :simple, title: 'Draft: Awesome merge_request', source_project: project, author: author)
      end

      before_all do
        project.add_developer(security_reviewer)
      end

      before do
        stub_licensed_features(security_scan_profiles: true)
        stub_application_setting(instance_level_ai_beta_features_enabled: true)
        allow(Ai::Catalog::FoundationalFlows::EnabledFlowsClient).to receive(:enabled?)
          .with('bl_security').and_return(true)
        profile = create(:security_scan_profile, namespace: project.root_ancestor, scan_type: :business_logic,
          projects: [project])
        create(:security_scan_profile_trigger, scan_profile: profile, trigger_type: :merge_request_pipeline,
          configuration_values: { post_review_threads: true })
        allow(::Gitlab::Duo::SecurityReview::Automatic).to receive(:trigger_for).and_return(flow_trigger)
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(author, :trigger_ai_flow, anything).and_return(true)
        allow(Ability).to receive(:allowed?).with(author, :create_duo_workflow_for_ci, anything).and_return(true)
      end

      it 'assigns the flow when another user marks it ready, billing the author', :aggregate_failures do
        service = described_class.new(project: project, current_user: current_user, params: ready)
        allow(service).to receive(:execute_flow_triggers).and_call_original
        expect(worker).to receive(:perform_async).with(merge_request.id)

        service.execute(merge_request)

        expect(merge_request.reviewers).to eq [security_reviewer]
        expect(service).not_to have_received(:execute_flow_triggers).with(anything, [security_reviewer], anything)
      end

      it 'does not run again when the merge request is marked ready a second time' do
        expect(worker).to receive(:perform_async).once

        update_merge_request(ready)
        update_merge_request(title: 'Draft: Awesome merge_request')
        update_merge_request(ready)
      end

      context 'when the flow service account is already a reviewer' do
        before do
          merge_request.update!(reviewers: [security_reviewer])
        end

        it 'does not start the flow' do
          expect(worker).not_to receive(:perform_async)

          update_merge_request(ready)
        end
      end

      context 'when the flow is assigned manually in the same update' do
        it 'starts it once, as the current user, through the flow triggers' do
          service = described_class.new(project: project, current_user: current_user,
            params: ready.merge(reviewer_ids: [security_reviewer.id]))

          allow(service).to receive(:execute_flow_triggers).and_call_original
          expect(worker).not_to receive(:perform_async)

          service.execute(merge_request)

          expect(service).to have_received(:execute_flow_triggers)
            .with(merge_request, [security_reviewer], :assign_reviewer).once
        end
      end

      context 'when the author cannot run the flow' do
        before do
          allow(Ability).to receive(:allowed?).with(author, :create_duo_workflow_for_ci, anything).and_return(false)
        end

        it 'does not assign the flow' do
          expect(worker).not_to receive(:perform_async)

          update_merge_request(ready)

          expect(merge_request.reviewers).to be_empty
        end
      end

      context 'when the Business Logic scan profile is not attached' do
        before do
          Security::ScanProfileProject.by_project_id(project.id).delete_all
        end

        it 'does not assign the flow' do
          update_merge_request(ready)

          expect(merge_request.reviewers).to be_empty
        end
      end
    end

    describe 'Automatic reviewer assignment' do
      let(:old_title) { 'Draft: Awesome merge_request' }
      let(:opts) { { title: 'Awesome merge_request' } }

      let(:merge_request) do
        create(
          :merge_request,
          :simple,
          title: old_title,
          source_project: project,
          author: create(:user)
        )
      end

      before do
        stub_licensed_features(code_owners: true)
        project.project_setting.update!(reviewer_assignment_strategy: 'code_owners')
      end

      context 'when MR transitions from draft to ready' do
        it 'enqueues the auto assign reviewers worker' do
          expect(::MergeRequests::AutoAssignReviewersWorker).to receive(:perform_async).with(merge_request.id)

          update_merge_request(opts)
        end
      end

      context 'when MR becomes draft' do
        let(:old_title) { 'Awesome merge_request' }
        let(:opts) { { title: 'Draft: Awesome merge_request' } }

        it 'does not enqueue the auto assign reviewers worker' do
          expect(::MergeRequests::AutoAssignReviewersWorker).not_to receive(:perform_async)

          update_merge_request(opts)
        end
      end

      context 'when title is not being changed' do
        let(:opts) { { description: 'Updated description' } }

        it 'does not enqueue the auto assign reviewers worker' do
          expect(::MergeRequests::AutoAssignReviewersWorker).not_to receive(:perform_async)

          update_merge_request(opts)
        end
      end

      context 'when the code_owners license is not available' do
        before do
          stub_licensed_features(code_owners: false)
        end

        it 'does not enqueue the auto assign reviewers worker' do
          expect(::MergeRequests::AutoAssignReviewersWorker).not_to receive(:perform_async)

          update_merge_request(opts)
        end
      end

      context 'when the project setting is disabled' do
        before do
          project.project_setting.update!(reviewer_assignment_strategy: 'disabled')
        end

        it 'does not enqueue the auto assign reviewers worker' do
          expect(::MergeRequests::AutoAssignReviewersWorker).not_to receive(:perform_async)

          update_merge_request(opts)
        end
      end
    end

    describe 'when v2_approval_rules flag is enabled' do
      let!(:existing_v1_any_rule) { create(:any_approver_rule, merge_request: merge_request) }
      let!(:existing_v1_rule) { create(:approval_merge_request_rule, merge_request: merge_request, name: 'rule 1') }
      let!(:existing_v2_any_rule) do
        create(
          :merge_requests_approval_rule,
          merge_request: merge_request,
          origin: :merge_request,
          project_id: project.id,
          rule_type: :any_approver
        )
      end

      let!(:existing_v2_rule) do
        create(
          :merge_requests_approval_rule,
          merge_request: merge_request,
          origin: :merge_request,
          project_id: project.id,
          name: 'rule 1')
      end

      let(:v1_rules) { merge_request.reload.approval_rules }
      let(:v2_rules) { merge_request.reload.v2_approval_rules }

      let(:opts) { { approval_rules_attributes: approval_rules_attributes } }
      let(:execute) { update_merge_request(opts) }

      before do
        stub_feature_flags(v2_approval_rules: true)
      end

      context 'when approval rules can be overridden' do
        before do
          merge_request.project.update!(disable_overriding_approvers_per_merge_request: false)
        end

        context 'approval_rules_attributes _destroy param is set' do
          let(:approval_rules_attributes) { [{ id: existing_v2_rule.id, _destroy: 1 }] }

          it 'deletes only v2 approval rules, not v1' do
            expect { execute }.to change { v2_rules.count }.from(2).to(1).and not_change { v1_rules.count }
          end
        end

        context 'new approval_rules_attribute is provided' do
          let(:approval_rules_attributes) { [{ name: 'New Rule', approvals_required: 1 }] }

          it 'creates only v2 rule, not v1' do
            execute

            expect(v1_rules.size).to eq(2)
            expect(v2_rules.size).to eq(3)
            expect(v2_rules.last.name).to eq('New Rule')
          end
        end

        context 'approval_rule name updated' do
          let(:approval_rules_attributes) { [{ id: existing_v2_rule.id, name: "updated name" }] }

          it 'updates only the v2 rule, not v1' do
            execute

            expect(existing_v1_rule.reload.name).to eq('rule 1')
            expect(existing_v2_rule.reload.name).to eq('updated name')
          end
        end

        context 'new approval_rule with groups and users is provided' do
          let(:accessible_group) { create(:group, :private) }
          let(:approval_rules_attributes) do
            [
              {
                name: 'Filtered Rule',
                approvals_required: 1,
                group_ids: [accessible_group.id, inaccessible_group.id],
                user_ids: [user2.id, outsider.id]
              }
            ]
          end

          let(:inaccessible_group) { create(:group, :private) }
          let(:outsider) { create(:user) }

          before do
            accessible_group.add_developer(user)
          end

          it 'creates v2 rule with only accessible groups and project members', :aggregate_failures do
            execute
            rule = v2_rules.find_by(name: 'Filtered Rule')

            expect(rule).to be_present
            expect(rule.approver_groups).to contain_exactly(accessible_group)
            expect(rule.approver_users).to contain_exactly(user2)
          end
        end
      end
    end

    context 'when a service account linked to a flow trigger' do
      let_it_be(:service_account) do
        create(:service_account, username: 'flow-trigger-1', composite_identity_enforced: true)
      end

      let(:review_flow_trigger) do
        create(:ai_flow_trigger, project: project, event_types: [2], user: service_account)
      end

      let(:assign_flow_trigger) do
        create(:ai_flow_trigger, project: project, event_types: [1], user: service_account)
      end

      let_it_be(:subscription_purchase) { create(:gitlab_subscription_add_on_purchase, :duo_core, :self_managed) }

      let(:run_service) { instance_double(::Ai::FlowTriggers::RunService) }

      let(:oauth_app) do
        create(:oauth_application, name: 'Duo Workflow', scopes: %w[ai_workflows mcp user:*])
      end

      before_all do
        project.add_developer(service_account)
      end

      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
        stub_ee_application_setting(duo_features_enabled: true)
        ::Ai::Setting.for_organization(current_user.organization).update!(duo_core_features_enabled: true)
        ::Ai::Setting.for_organization(project.organization).update!(duo_workflow_oauth_application: oauth_app)
      end

      context 'when this account is assigned', :sidekiq_inline do
        it 'triggers the AI flow' do
          expect(run_service).to receive(:execute).with(
            { input: merge_request.iid.to_s, event: :assign, triggered_by_username: current_user.username }
          )
          expect(::Ai::FlowTriggers::RunService).to receive(:new)
            .with(
              project: project, current_user: current_user,
              resource: merge_request, flow_trigger: assign_flow_trigger, parent_workflow: nil
            ).and_return(run_service)

          update_merge_request({ assignee_ids: [service_account.id] })
        end
      end

      context 'when requesting review from this account' do
        it 'triggers the AI flow' do
          expect(run_service).to receive(:execute).with(
            { input: merge_request.iid.to_s, event: :assign_reviewer, triggered_by_username: current_user.username }
          )
          expect(::Ai::FlowTriggers::RunService).to receive(:new)
            .with(
              project: project, current_user: current_user,
              resource: merge_request, flow_trigger: review_flow_trigger, parent_workflow: nil
            ).and_return(run_service)

          update_merge_request({ reviewer_ids: [service_account.id] })
        end

        it 'keeps the human as the attributed actor' do
          review_flow_trigger

          allow(::Ai::FlowTriggers::RunService).to receive(:new).and_wrap_original do |method, **kwargs|
            method.call(**kwargs).tap do |service|
              allow(service).to receive(:execute).and_return(ServiceResponse.success)
            end
          end

          update_merge_request({ reviewer_ids: [service_account.id] })

          expect(::Gitlab::Auth::Identity.new(service_account).link_context).to eq(:permission_check)
          expect(::Gitlab::Auth::Identity.resolve_composite_identity_actor(current_user)).to eq(current_user)
        end
      end

      context 'when requesting review from two accounts at once' do
        let_it_be(:other_service_account) do
          create(:service_account, username: 'flow-trigger-2', composite_identity_enforced: true)
        end

        let(:other_review_flow_trigger) do
          create(:ai_flow_trigger, project: project, event_types: [2], user: other_service_account)
        end

        let(:triggered_for) { [] }

        before_all do
          project.add_developer(other_service_account)
        end

        before do
          review_flow_trigger
          other_review_flow_trigger

          allow(::Ai::FlowTriggers::RunService).to receive(:new).and_wrap_original do |method, **kwargs|
            method.call(**kwargs).tap do |service|
              allow(service).to receive(:execute) do
                triggered_for << kwargs[:flow_trigger].service_account.username
                ServiceResponse.success
              end
            end
          end
        end

        it 'assigns both reviewers and triggers both AI flows' do
          expect { update_merge_request({ reviewer_ids: [service_account.id, other_service_account.id] }) }
            .not_to raise_error

          expect(merge_request.reload.reviewers).to contain_exactly(service_account, other_service_account)
          expect(triggered_for).to contain_exactly('flow-trigger-1', 'flow-trigger-2')
        end

        it 'keeps the human as the attributed actor for both service accounts' do
          update_merge_request({ reviewer_ids: [service_account.id, other_service_account.id] })

          expect(::Gitlab::Auth::Identity.new(service_account).link_context).to eq(:permission_check)
          expect(::Gitlab::Auth::Identity.new(other_service_account).link_context).to eq(:permission_check)
          expect(::Gitlab::SafeRequestStore.store[::Gitlab::Auth::Identity::AUTHENTICATED_IDENTITY_KEY]).to be_nil
          expect(::Gitlab::Auth::Identity.resolve_composite_identity_actor(current_user)).to eq(current_user)
        end
      end

      context 'when requesting review from a service account with an inherited group trigger' do
        let(:group) { create(:group) }
        let(:project) { create(:project, :repository, group: group, maintainers: user, developers: [user2, user3]) }
        let(:inherited_sa) do
          create(:service_account, username: 'inherited-sa', composite_identity_enforced: true,
            provisioned_by_group: group)
        end

        let(:inheritance_consumer) do
          create(:ai_catalog_item_consumer, :inheritance, group: group, service_account: inherited_sa)
        end

        let(:inherited_trigger) do
          create(:ai_flow_trigger, :for_inheritance_consumer,
            group: group,
            ai_catalog_item_consumer: inheritance_consumer,
            event_types: [Ai::FlowTrigger::EVENT_TYPES[:assign_reviewer]])
        end

        before do
          project.add_developer(inherited_sa)
          inherited_trigger
        end

        it 'triggers the AI flow for the inherited trigger' do
          expect(::Ai::FlowTriggers::RunService).to receive(:new).with(
            hash_including(flow_trigger: inherited_trigger)
          ).and_return(run_service)
          expect(run_service).to receive(:execute)

          update_merge_request({ reviewer_ids: [inherited_sa.id] })
        end
      end
    end

    describe '#use_duo_agent_platform?' do
      let(:service) { described_class.new(project: project, current_user: user, params: {}) }

      it 'delegates to Gitlab::Duo::CodeReview.dap?' do
        expect(::Gitlab::Duo::CodeReview).to receive(:dap?)
          .with(user: user, container: merge_request.project)
          .and_call_original

        service.send(:use_duo_agent_platform?, merge_request)
      end
    end
  end
end
