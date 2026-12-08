# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeRequests::CreateService, feature_category: :code_review_workflow do
  include ProjectForksHelper

  let(:project) { create(:project, :repository) }
  let(:service) { described_class.new(project: project, current_user: user, params: opts) }
  let(:opts) do
    {
      title: 'Awesome merge_request',
      description: 'please fix',
      source_branch: 'feature',
      target_branch: 'master',
      force_remove_source_branch: '1'
    }
  end

  before do
    allow(service).to receive(:execute_hooks)
  end

  describe '#execute' do
    let(:user) { create(:user) }

    before do
      project.add_maintainer(user)
    end

    it 'temporarily unapproves the MR' do
      mr = service.execute

      expect(mr.temporarily_unapproved?).to be_truthy
    end

    context 'pending initial auto reviewer assignment' do
      before do
        stub_licensed_features(code_owners: true)
        project.project_setting.update!(reviewer_assignment_strategy: 'code_owners')
      end

      it 'marks the MR as pending initial auto-assign and enqueues SyncCodeOwner' do
        expect(::MergeRequests::ReviewerAssignment::PendingInitialAssignment)
          .to receive(:mark).with(kind_of(MergeRequest))
        expect(::MergeRequests::SyncCodeOwnerApprovalRulesWorker).to receive(:perform_async)
          .with(kind_of(Integer), 'expire_unapproved_key' => true)

        service.execute
      end

      context 'when the project setting is disabled' do
        before do
          project.project_setting.update!(reviewer_assignment_strategy: 'disabled')
        end

        it 'does not mark the MR as pending initial auto-assign' do
          expect(::MergeRequests::ReviewerAssignment::PendingInitialAssignment).not_to receive(:mark)

          service.execute
        end
      end
    end

    it 'schedules refresh of code owners for the merge request' do
      Sidekiq::Testing.fake! do
        expect { service.execute }.to change { ::MergeRequests::SyncCodeOwnerApprovalRulesWorker.jobs.size }.by(1)
        ::MergeRequests::SyncCodeOwnerApprovalRulesWorker.clear
      end
    end

    context 'report approvers' do
      it 'refreshes report approvers for the merge request' do
        expect_next_instance_of(::MergeRequests::SyncReportApproverApprovalRules) do |service|
          expect(service).to receive(:execute)
        end

        service.execute
      end
    end

    describe 'security policy violations' do
      let!(:protected_branch) { create(:protected_branch, project: project, name: opts[:target_branch]) }
      let!(:scan_result_policy_read) { create(:scan_result_policy_read, :targeting_commits, project: project) }
      let!(:approval_project_rule) do
        create(:approval_project_rule, :any_merge_request, project: project,
          scan_result_policy_read: scan_result_policy_read)
      end

      before do
        stub_licensed_features(security_orchestration_policies: true, report_approver_rules: true)
      end

      # NewMergeRequestWorker resolves the violations, so they must exist before it
      # is enqueued or they can stay `running` forever.
      shared_examples 'creates running violations before scheduling MR preparation' do
        it 'creates running policy violations before NewMergeRequestWorker is enqueued' do
          violations_at_enqueue = nil

          allow(NewMergeRequestWorker).to receive(:perform_async) do |merge_request_id, _user_id|
            violations_at_enqueue =
              Security::ScanResultPolicyViolation.where(merge_request_id: merge_request_id).to_a
          end

          merge_request = service.execute

          expect(violations_at_enqueue).not_to be_nil, 'NewMergeRequestWorker was never enqueued'
          expect(violations_at_enqueue.map(&:status)).to eq(['running'])
          expect(violations_at_enqueue.map(&:project_id)).to eq([merge_request.target_project_id])
        end
      end

      it_behaves_like 'creates running violations before scheduling MR preparation'

      context 'when the merge request comes from a personal-namespace fork' do
        let(:forked_project) do
          # An outer `before` references `service`, which evaluates this `let` before
          # any hook in this context could run, so the membership is granted inline.
          project.add_maintainer(user)

          fork_project(project, user, repository: true, namespace: user.namespace)
        end

        let(:service) do
          described_class.new(
            project: forked_project,
            current_user: user,
            params: opts.merge(target_project_id: project.id)
          )
        end

        it_behaves_like 'creates running violations before scheduling MR preparation'
      end
    end

    it_behaves_like 'new issuable with scoped labels' do
      let(:parent) { project }
      let(:service_result) { described_class.new(**args).execute }
      let(:issuable) { service_result }
    end

    it_behaves_like 'service with multiple reviewers' do
      let(:execute) { service.execute }
    end

    it_behaves_like 'service with approval rules' do
      let(:execute) { service.execute }
    end

    context 'when v2_approval_rules flag is enabled' do
      let(:accessible_group) { create(:group, :private) }
      let(:opts) do
        {
          title: 'Awesome merge_request',
          description: 'please fix',
          source_branch: 'feature',
          target_branch: 'master',
          force_remove_source_branch: '1',
          approval_rules_attributes: [
            {
              name: 'Filtered Rule',
              approvals_required: 1,
              group_ids: [accessible_group.id, inaccessible_group.id],
              user_ids: [project_member.id, outsider.id]
            }
          ]
        }
      end

      let(:inaccessible_group) { create(:group, :private) }
      let(:project_member) { create(:user) }
      let(:outsider) { create(:user) }

      before do
        stub_feature_flags(v2_approval_rules: true)
        accessible_group.add_developer(user)
        project.add_reporter(project_member)
      end

      it 'creates a v2 approval rule with only accessible groups and project members', :aggregate_failures do
        mr = service.execute
        rule = mr.v2_approval_rules.find_by(name: 'Filtered Rule')

        expect(rule).to be_present
        expect(rule.approver_groups).to contain_exactly(accessible_group)
        expect(rule.approver_users).to contain_exactly(project_member)
      end
    end

    it 'sends the audit streaming event' do
      audit_context = {
        name: 'merge_request_create',
        stream_only: true,
        author: user,
        scope: project,
        message: 'Added merge request'
      }

      expect(::Gitlab::Audit::Auditor).to receive(:audit).with(hash_including(audit_context))

      service.execute
    end

    describe 'Automatic Duo Code Review' do
      let(:ai_review_allowed) { true }
      let(:auto_duo_code_review) { true }
      let(:duo_enabled_project_setting) { true }
      let(:duo) { ::Users::Internal.in_organization(project.organization_id).duo_code_review_bot }
      let(:created_merge_request) { service.execute }

      before do
        allow(project).to receive(:auto_duo_code_review_enabled).and_return(auto_duo_code_review)
        allow(::Gitlab::Duo::CodeReview).to receive(:automatic_review_available?).with(project).and_return(true)
        allow(project.project_setting).to receive(:duo_features_enabled?).and_return(duo_enabled_project_setting)
        allow_next_instance_of(MergeRequest) do |merge_request|
          allow(::Gitlab::Duo::CodeReview).to receive(:allowed_for_merge_request?)
            .with(user: user, merge_request: merge_request)
            .and_return(ai_review_allowed)
        end
      end

      it 'adds Duo as a reviewer' do
        expect(created_merge_request.reviewers).to eq [duo]
      end

      context 'when the author is in a different organization than the project' do
        let_it_be(:other_organization) { create(:organization) }
        let_it_be(:user) { create(:user, organization: other_organization) }

        it 'adds the Duo Code Review bot of the organization of the project' do
          expect(created_merge_request.reviewers).to eq [duo]
        end
      end

      context 'when another reviewer exists' do
        let(:opts) do
          super().merge(reviewer_ids: [user.id])
        end

        it 'adds Duo as a reviewer' do
          expect(created_merge_request.reviewers).to match_array [user, duo]
        end
      end

      context 'when Duo Code Review feature is not allowed' do
        let(:ai_review_allowed) { false }

        it 'does not add Duo as a reviewer' do
          expect(created_merge_request.reviewers).to be_empty
        end
      end

      context 'when the merge request author cannot create a pipeline for the Code Review Flow' do
        before do
          allow(::Gitlab::Duo::CodeReview).to receive(:dap?).and_return(true)
          allow(Ability).to receive(:allowed?).and_call_original
          allow(Ability).to receive(:allowed?).with(user, :create_duo_workflow_for_ci, project).and_return(false)
        end

        it 'does not add Duo as a reviewer and logs the skip', :aggregate_failures do
          allow(::Gitlab::AppLogger).to receive(:info).and_call_original
          expect(::Gitlab::AppLogger).to receive(:info).with(hash_including(
            message: 'Automatic Duo Code Review skipped: author cannot create the flow pipeline',
            Labkit::Fields::GL_USER_ID => user.id
          ))

          expect(created_merge_request.reviewers).to be_empty
        end
      end

      context 'when the MR is draft' do
        let(:opts) do
          super().merge(title: 'Draft: Awesome merge_request')
        end

        it 'does not add Duo as a reviewer' do
          expect(created_merge_request.reviewers).to be_empty
        end
      end

      context 'when Auto Duo Code Review project setting is disabled' do
        let(:auto_duo_code_review) { false }

        it 'does not add Duo as a reviewer' do
          expect(created_merge_request.reviewers).to be_empty
        end
      end

      context 'when an automated rule excludes the merge request' do
        before do
          allow(project.repository).to receive(:blob_data_at).and_call_original
          allow(project.repository).to receive(:blob_data_at)
            .with(anything, ::Gitlab::Duo::CodeReview::AutomatedRulesParser::FILE_PATH).and_return(
            <<~YAML
              exclude:
                target_branches:
                  - "master"
            YAML
          )
        end

        it 'does not add Duo as a reviewer' do
          expect(created_merge_request.reviewers).to be_empty
        end

        context 'when the rule does not match the merge request' do
          before do
            allow(project.repository).to receive(:blob_data_at)
              .with(anything, ::Gitlab::Duo::CodeReview::AutomatedRulesParser::FILE_PATH).and_return(
              <<~YAML
                exclude:
                  target_branches:
                    - "some-other-branch"
              YAML
            )
          end

          it 'adds Duo as a reviewer' do
            expect(created_merge_request.reviewers).to match_array [duo]
          end
        end
      end

      context 'when project setting disables duo' do
        let(:duo_enabled_project_setting) { false }

        before do
          allow(::Gitlab::Duo::CodeReview).to receive(:automatic_review_available?).with(project).and_return(false)
        end

        it 'does not add Duo as a reviewer' do
          expect(created_merge_request.reviewers).to be_empty
        end
      end
    end

    describe 'Automatic Duo security review' do
      let(:security_reviewer) { create(:user, :service_account) }
      let(:flow_trigger) do
        instance_double(::Ai::FlowTrigger, service_account: security_reviewer, service_account_id: security_reviewer.id)
      end

      let(:created_merge_request) { service.execute }

      def attach_scan_profile(scan_type, configuration_values = nil)
        profile = create(:security_scan_profile, namespace: project.root_ancestor, scan_type: scan_type,
          projects: [project])
        create(:security_scan_profile_trigger, scan_profile: profile, trigger_type: :merge_request_pipeline,
          configuration_values: configuration_values)
      end

      before do
        stub_licensed_features(security_scan_profiles: true)
        attach_scan_profile(:business_logic, post_review_threads: true)
        stub_application_setting(instance_level_ai_beta_features_enabled: true)
        allow(Ai::Catalog::FoundationalFlows::EnabledFlowsClient).to receive(:enabled?)
          .with('bl_security').and_return(true)
        allow(::Gitlab::Duo::SecurityReview::Automatic).to receive(:trigger_for).and_return(flow_trigger)
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :trigger_ai_flow, anything).and_return(true)
        allow(Ability).to receive(:allowed?).with(user, :create_duo_workflow_for_ci, anything).and_return(true)
      end

      it 'adds the flow service account as a reviewer and leaves the start to AfterCreateService' do
        expect(::Ai::FlowTriggers::AutomaticSecurityReviewWorker).not_to receive(:perform_async)
        expect(::Ai::FlowTriggers::RunService).not_to receive(:new)

        expect(created_merge_request.reviewers).to eq [security_reviewer]
      end

      it 'tells AfterCreateService to start the automatic review' do
        expect(NewMergeRequestWorker).to receive(:perform_async)
          .with(kind_of(Integer), user.id, { 'auto_security_review' => true })

        created_merge_request
      end

      context 'when the flow service account is added as a reviewer by hand' do
        let(:opts) { super().merge(reviewer_ids: [security_reviewer.id]) }

        before do
          project.add_developer(security_reviewer)
          allow(service).to receive(:execute_flow_triggers)
        end

        it 'runs it once through the flow trigger and not through AfterCreateService', :aggregate_failures do
          expect(NewMergeRequestWorker).to receive(:perform_async).with(kind_of(Integer), user.id, {})

          created_merge_request

          expect(service).to have_received(:execute_flow_triggers)
            .with(kind_of(MergeRequest), [security_reviewer], :assign_reviewer).once
        end
      end

      shared_examples 'does not add the flow service account as a reviewer' do
        it 'does not add it' do
          expect(created_merge_request.reviewers).not_to include(security_reviewer)
        end
      end

      context 'when the merge request is a draft' do
        let(:opts) { super().merge(title: 'Draft: Awesome merge_request') }

        it_behaves_like 'does not add the flow service account as a reviewer'
      end

      context 'when the Business Logic scan profile is not attached' do
        before do
          Security::ScanProfileProject.by_project_id(project.id).delete_all
        end

        it_behaves_like 'does not add the flow service account as a reviewer'
      end

      context 'when only another scan type is attached' do
        before do
          Security::ScanProfileProject.by_project_id(project.id).delete_all
          attach_scan_profile(:sast)
        end

        it_behaves_like 'does not add the flow service account as a reviewer'
      end

      context 'when the project has no Security Review Flow trigger' do
        let(:flow_trigger) { nil }

        it 'adds no reviewer' do
          expect(created_merge_request.reviewers).to be_empty
        end
      end

      context 'when the author cannot run the flow' do
        before do
          allow(Ability).to receive(:allowed?).with(user, :trigger_ai_flow, anything).and_return(false)
        end

        it_behaves_like 'does not add the flow service account as a reviewer'
      end

      context 'when the merge request comes from a fork' do
        let(:forked_project) do
          # The outer `before` evaluates `service` first, so the membership is granted inline.
          project.add_maintainer(user)

          fork_project(project, user, repository: true, namespace: user.namespace)
        end

        let(:service) do
          described_class.new(project: forked_project, current_user: user,
            params: opts.merge(target_project_id: project.id))
        end

        it_behaves_like 'does not add the flow service account as a reviewer'
      end
    end

    context 'when the description requests a Duo Code Review level' do
      let(:duo) { ::Users::Internal.in_organization(project.organization_id).duo_code_review_bot }
      let(:opts) { super().merge(description: "/assign_reviewer @#{duo.username} -lite") }

      before do
        stub_application_setting(instance_level_ai_beta_features_enabled: true)
        allow_next_instance_of(MergeRequest) do |merge_request|
          allow(::Gitlab::Duo::CodeReview).to receive(:allowed_for_merge_request?)
            .with(user: user, merge_request: merge_request).and_return(true)
        end
      end

      it 'passes the level to NewMergeRequestWorker' do
        expect(NewMergeRequestWorker).to receive(:perform_async)
          .with(kind_of(Integer), user.id, { 'duo_code_review_depth' => 'lite' })

        expect(service.execute.reviewers).to contain_exactly(duo)
      end

      context 'when the duo_code_review_standard_flow feature flag is disabled' do
        before do
          stub_feature_flags(duo_code_review_standard_flow: false)
        end

        it 'enqueues NewMergeRequestWorker without a level' do
          expect(NewMergeRequestWorker).to receive(:perform_async).with(kind_of(Integer), user.id, {})

          service.execute
        end
      end
    end

    context 'when created during a Duo workflow request' do
      let(:created_merge_request) { service.execute }
      let(:workflow) { create(:duo_workflows_workflow, project: project, user: user) }

      around do |example|
        ::Gitlab::ApplicationContext.with_context(duo_workflow_id: workflow.id.to_s) { example.run }
      end

      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
        stub_ee_application_setting(duo_features_enabled: true)
        allow(user).to receive(:allowed_to_use?).with(:duo_agent_platform, anything).and_return(true)
      end

      it 'records a created link from the workflow to the new merge request' do
        expect { created_merge_request }.to change { Ai::DuoWorkflows::WorkflowMergeRequest.count }.by(1)

        link = Ai::DuoWorkflows::WorkflowMergeRequest.order(:id).last
        expect(link).to have_attributes(
          workflow: workflow,
          merge_request_id: created_merge_request.id,
          link_type: 'created'
        )
      end

      it 'records the link before NewMergeRequestWorker is queued' do
        expect(NewMergeRequestWorker).to receive(:perform_async) do |merge_request_id|
          expect(Ai::DuoWorkflows::WorkflowMergeRequest.where(workflow: workflow, merge_request_id: merge_request_id))
            .to exist
        end

        created_merge_request
      end

      context 'when no Duo workflow id is in the request context' do
        around do |example|
          ::Gitlab::ApplicationContext.with_context(duo_workflow_id: nil) { example.run }
        end

        it 'does not record a link' do
          expect { created_merge_request }.not_to change { Ai::DuoWorkflows::WorkflowMergeRequest.count }
        end
      end

      context 'when the current user is not authorized to update the workflow' do
        let(:workflow) { create(:duo_workflows_workflow, project: project, user: create(:user)) }

        it 'does not record a link' do
          expect { created_merge_request }.not_to change { Ai::DuoWorkflows::WorkflowMergeRequest.count }
        end
      end

      it 'does not fail merge request creation when linking raises' do
        allow(::Ai::DuoWorkflows::LinkArtifactService).to receive(:new).and_raise(StandardError)
        expect(::Gitlab::ErrorTracking).to receive(:track_exception)

        expect(created_merge_request).to be_persisted
      end

      it 'does not fail merge request creation when the workflow lookup raises' do
        allow(::Ai::DuoWorkflows::Workflow).to receive(:find_by_id).and_raise(StandardError)
        expect(::Gitlab::ErrorTracking).to receive(:track_exception).at_least(:once)

        expect(created_merge_request).to be_persisted
      end

      describe 'the closing link to the work item of the session' do
        let(:work_item) { create(:work_item, :task, project: project) }
        let(:workflow_user) { user }
        let(:workflow) do
          create(:duo_workflows_workflow, project: project, user: workflow_user, workflow_definition: 'developer/v1',
            trigger_event_type: :work_item, work_item: work_item)
        end

        let(:closing_links) do
          created_merge_request.merge_request_closing_issues.map { |link| [link.issue_id, link.from_mr_description] }
        end

        it 'links the work item as closed by the merge request, outside the description' do
          expect(closing_links).to eq([[work_item.id, false]])
        end

        context 'when the current user is not authorized to update the workflow' do
          let(:workflow_user) { create(:user) }

          it 'links nothing', :aggregate_failures do
            expect(::Ai::DuoWorkflows::LinkClosingWorkItemService).not_to receive(:new)

            expect(closing_links).to be_empty
          end
        end

        context 'when the link raises' do
          before do
            allow(::Ai::DuoWorkflows::LinkClosingWorkItemService).to receive(:new).and_raise(StandardError)
          end

          it 'creates the merge request and tracks the error', :aggregate_failures do
            expect(::Gitlab::ErrorTracking).to receive(:track_exception)
              .with(an_instance_of(StandardError), workflow_id: workflow.id.to_s)

            expect(created_merge_request).to be_persisted
            expect(closing_links).to be_empty
          end
        end
      end

      context 'when the workflow runs a flow that reuses open merge requests' do
        let(:workflow) do
          create(:duo_workflows_workflow, project: project, user: user, workflow_definition: 'fix_pipeline/v1')
        end

        let(:pipeline) { create(:ci_pipeline, project: project) }
        let(:expected_key) { "fix_pipeline/v1:pipeline-ref-sha:#{Digest::SHA256.hexdigest(pipeline.ref)}" }

        before do
          create(:duo_workflows_workflow_pipeline, workflow: workflow, pipeline: pipeline)
        end

        it 'stores the derived idempotency key on the link' do
          expect(created_merge_request).to be_persisted

          link = Ai::DuoWorkflows::WorkflowMergeRequest.order(:id).last
          expect(link.idempotency_key).to eq(expected_key)
        end

        context 'when an open merge request already exists for the key' do
          let!(:existing_merge_request) { create(:merge_request, source_project: project) }

          before do
            create(:duo_workflows_workflow_merge_request, workflow: workflow,
              merge_request: existing_merge_request, link_type: :created, idempotency_key: expected_key)
          end

          it 'returns the existing merge request without creating a new one', :aggregate_failures do
            expect { created_merge_request }.not_to change { MergeRequest.count }
            expect(created_merge_request).to eq(existing_merge_request)
          end
        end

        context 'when the merge request recorded for the key is not readable by the user' do
          let_it_be(:other_project) { create(:project, :private, :repository) }
          let_it_be(:unreadable_merge_request) { create(:merge_request, source_project: other_project) }

          before do
            create(:duo_workflows_workflow_merge_request, workflow: workflow,
              merge_request: unreadable_merge_request, link_type: :created, idempotency_key: expected_key)
          end

          it 'creates a new merge request' do
            expect(created_merge_request).to be_persisted
            expect(created_merge_request).not_to eq(unreadable_merge_request)
          end
        end

        context 'when the merge request recorded for the key is closed' do
          let!(:closed_merge_request) { create(:merge_request, :closed, source_project: project) }

          before do
            create(:duo_workflows_workflow_merge_request, workflow: workflow,
              merge_request: closed_merge_request, link_type: :created, idempotency_key: expected_key)
          end

          it 'creates a new merge request' do
            expect(created_merge_request).to be_persisted
            expect(created_merge_request).not_to eq(closed_merge_request)
          end
        end
      end
    end
  end

  describe '#execute with blocking merge requests', :clean_gitlab_redis_shared_state do
    let(:opts) { { title: 'Blocked MR', source_branch: 'feature', target_branch: 'master' } }
    let(:user) { project.first_owner }

    it 'delegates to MergeRequests::UpdateBlocksService' do
      expect(MergeRequests::UpdateBlocksService)
        .to receive(:extract_params!)
        .and_return(:extracted_params)

      expect_next_instance_of(MergeRequests::UpdateBlocksService) do |block_service|
        expect(block_service.merge_request.title).to eq('Blocked MR')
        expect(block_service.current_user).to eq(user)
        expect(block_service.params).to eq(:extracted_params)

        expect(block_service).to receive(:execute)
      end

      service.execute
    end
  end
end
