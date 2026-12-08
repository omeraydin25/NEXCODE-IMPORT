# frozen_string_literal: true

require 'spec_helper'

RSpec.shared_examples 'authorize read pipeline' do
  context 'with public project with private builds' do
    let_it_be(:project) { create(:project, :public, :builds_private) }

    let(:comparison_status) { {} }

    it 'restricts access to signed out users' do
      sign_out viewer

      subject

      expect(response).to have_gitlab_http_status(:not_found)
    end

    it 'restricts access to other users' do
      sign_in create(:user)

      subject

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end
end

RSpec.shared_examples 'pending pipeline response' do
  context 'when pipeline is pending' do
    let(:comparison_status) { nil }

    before do
      merge_request.head_pipeline.run!
    end

    it 'sends polling interval' do
      expect(::Gitlab::PollingInterval).to receive(:set_header)

      subject
    end

    it 'returns 204 HTTP status' do
      subject

      expect(response).to have_gitlab_http_status(:no_content)
    end
  end
end

RSpec.shared_examples 'comparable report' do
  context 'when comparison is being processed' do
    let(:comparison_status) { { status: :parsing } }

    it 'sends polling interval' do
      expect(::Gitlab::PollingInterval).to receive(:set_header)

      subject
    end

    it 'returns 204 HTTP status' do
      subject

      expect(response).to have_gitlab_http_status(:no_content)
    end
  end

  context 'when comparison is done' do
    let(:comparison_status) { { status: :parsed, data: { added: [], fixed: [], existing: [] } } }

    it 'does not send polling interval' do
      expect(::Gitlab::PollingInterval).not_to receive(:set_header)

      subject
    end

    it 'returns 200 HTTP status' do
      subject

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response).to eq({ "added" => [], "fixed" => [], "existing" => [] })
    end
  end

  context 'when user created corrupted reports' do
    let(:error_string) { 'Report parsing error' }
    let(:comparison_status) { { status: :error, status_reason: error_string } }

    it 'does not send polling interval' do
      expect(::Gitlab::PollingInterval).not_to receive(:set_header)

      subject
    end

    it 'returns 400 HTTP status' do
      subject

      expect(response).to have_gitlab_http_status(:bad_request)
    end

    it 'returns an error string' do
      subject

      expect(json_response['status_reason']).to eq error_string
      expect(json_response['errors']).to match_array [error_string]
    end
  end
end

RSpec.describe Projects::MergeRequestsController, feature_category: :code_review_workflow do
  include ProjectForksHelper

  let_it_be_with_refind(:project) { create(:project, :repository) }
  let_it_be(:author) { create(:user) }

  let(:merge_request) { create(:merge_request_with_diffs, source_project: project, author: author) }
  let(:user) { project.creator }
  let(:viewer) { user }

  before do
    stub_licensed_features(security_dashboard: true)
    sign_in(viewer)
  end

  describe 'PUT update', feature_category: :code_review_workflow do
    let_it_be_with_reload(:merge_request) do
      create(:merge_request_with_diffs, source_project: project, author: author)
    end

    before do
      project.update!(approvals_before_merge: 2)
    end

    def update_merge_request(params = {})
      post :update,
        params: {
          namespace_id: merge_request.target_project.namespace.to_param,
          project_id: merge_request.target_project.to_param,
          id: merge_request.iid,
          merge_request: params
        }
    end

    context 'when the merge request requires approval' do
      before do
        project.update!(approvals_before_merge: 1)
      end

      it_behaves_like 'update invalid issuable', MergeRequest
    end

    context 'when overriding approvers per MR' do
      before do
        project.update!(approvals_before_merge: 1)
      end

      context 'when enabled' do
        before do
          project.update!(disable_overriding_approvers_per_merge_request: false)
        end

        it 'updates approvals' do
          update_merge_request(approvals_before_merge: 2)

          expect(merge_request.reload.approvals_before_merge).to eq(2)
        end

        it 'does not allow approvels before merge lower than the project setting' do
          update_merge_request(approvals_before_merge: 0)

          expect(merge_request.reload.approvals_before_merge).to eq(1)
        end

        it 'creates rules' do
          users = create_list(:user, 3)
          users.each { |user| project.add_developer(user) }

          update_merge_request(approval_rules_attributes: [
            { name: 'foo', user_ids: users.map(&:id), approvals_required: 3 }
          ])

          expect(merge_request.reload.approval_rules.size).to eq(1)

          rule = merge_request.reload.approval_rules.first

          expect(rule.name).to eq('foo')
          expect(rule.approvals_required).to eq(3)
        end
      end

      context 'when disabled' do
        let_it_be(:new_approver) { create(:user, developer_of: project) }

        before do
          project.update!(disable_overriding_approvers_per_merge_request: true)
        end

        it 'does not update approvals_before_merge' do
          update_merge_request(approvals_before_merge: 2)

          expect(merge_request.reload.approvals_before_merge).to be_nil
        end

        it 'does not create approval rules' do
          update_merge_request(
            approval_rules_attributes: [
              {
                name: 'Test',
                user_ids: [new_approver.id],
                approvals_required: 1
              }
            ]
          )

          expect(merge_request.reload.approval_rules).to be_empty
        end
      end
    end

    shared_examples 'approvals_before_merge param' do
      before do
        project.update!(approvals_before_merge: 2)
      end

      context 'when approvals_before_merge is not set for the existing MR' do
        context 'when it is less than the one in the target project' do
          before do
            update_merge_request(approvals_before_merge: 1)
          end

          it 'sets the param to the sames as the project' do
            expect(merge_request.reload.approvals_before_merge).to eq(2)
          end

          it 'updates the merge request' do
            expect(merge_request).to be_valid
            expect(response).to redirect_to(project_merge_request_path(merge_request.target_project, merge_request))
          end
        end

        context 'when it is equal to the one in the target project' do
          before do
            update_merge_request(approvals_before_merge: 2)
          end

          it 'sets the param to the same as the project' do
            expect(merge_request.reload.approvals_before_merge).to eq(2)
          end

          it 'updates the merge request' do
            expect(merge_request.reload).to be_valid
            expect(response).to redirect_to(project_merge_request_path(merge_request.target_project, merge_request))
          end
        end

        context 'when it is greater than the one in the target project' do
          before do
            update_merge_request(approvals_before_merge: 3)
          end

          it 'saves the param in the merge request' do
            expect(merge_request.reload.approvals_before_merge).to eq(3)
          end

          it 'updates the merge request' do
            expect(merge_request.reload).to be_valid
            expect(response).to redirect_to(project_merge_request_path(merge_request.target_project, merge_request))
          end
        end
      end

      context 'when approvals_before_merge is set for the existing MR' do
        before do
          merge_request.update_attribute(:approvals_before_merge, 4)
        end

        context 'when it is not set' do
          before do
            update_merge_request(title: 'New title')
          end

          it 'does not change the merge request' do
            expect(merge_request.reload.approvals_before_merge).to eq(4)
          end

          it 'updates the merge request' do
            expect(merge_request.reload).to be_valid
            expect(response).to redirect_to(project_merge_request_path(merge_request.target_project, merge_request))
          end
        end

        context 'when it is less than the one in the target project' do
          before do
            update_merge_request(approvals_before_merge: 1)
          end

          it 'sets the param to the same as the target project' do
            expect(merge_request.reload.approvals_before_merge).to eq(2)
          end

          it 'updates the merge request' do
            expect(merge_request.reload).to be_valid
            expect(response).to redirect_to(project_merge_request_path(merge_request.target_project, merge_request))
          end
        end

        context 'when it is equal to the one in the target project' do
          before do
            update_merge_request(approvals_before_merge: 2)
          end

          it 'sets the param to the same as the target project' do
            expect(merge_request.reload.approvals_before_merge).to eq(2)
          end

          it 'updates the merge request' do
            expect(merge_request.reload).to be_valid
            expect(response).to redirect_to(project_merge_request_path(merge_request.target_project, merge_request))
          end
        end

        context 'when it is greater than the one in the target project' do
          before do
            update_merge_request(approvals_before_merge: 3)
          end

          it 'saves the param in the merge request' do
            expect(merge_request.reload.approvals_before_merge).to eq(3)
          end

          it 'updates the merge request' do
            expect(merge_request.reload).to be_valid
            expect(response).to redirect_to(project_merge_request_path(merge_request.target_project, merge_request))
          end
        end
      end
    end

    context 'when the MR targets the project' do
      it_behaves_like 'approvals_before_merge param'
    end

    context 'when the project is a fork' do
      let(:upstream) { create(:project, :repository) }
      let(:project) { fork_project(upstream, nil, repository: true) }

      context 'when the MR target upstream' do
        let(:merge_request) { create(:merge_request, title: 'This is targeting upstream', source_project: project, target_project: upstream) }

        before do
          upstream.add_developer(user)
          upstream.update!(approvals_before_merge: 2)
        end

        it_behaves_like 'approvals_before_merge param'
      end

      context 'when the MR target the fork' do
        let(:merge_request) { create(:merge_request, title: 'This is targeting the fork', source_project: project, target_project: project) }

        it_behaves_like 'approvals_before_merge param'
      end
    end
  end

  describe 'POST #merge', feature_category: :code_review_workflow do
    let(:base_params) do
      {
        namespace_id: project.namespace,
        project_id: project,
        id: merge_request.iid,
        squash: false,
        format: 'json'
      }
    end

    context 'with STRATEGY_MERGE_WHEN_CHECKS_PASS requested' do
      def merge_when_pipeline_succeeds
        post :merge, params: base_params.merge(sha: merge_request.diff_head_sha, merge_when_pipeline_succeeds: '1',
          auto_merge_strategy: ::AutoMergeService::STRATEGY_MERGE_WHEN_CHECKS_PASS)
      end

      shared_examples_for 'merge MR when checks pass' do
        it 'sets the MR to merge when it gets approved and the pipeline succeeds' do
          merge_when_pipeline_succeeds

          expect(json_response).to eq('status' => 'merge_when_checks_pass')
        end
      end

      describe 'mergeable conditions' do
        context 'when pipeline is active and no approvals are required' do
          let_it_be(:project) { create(:project, :repository, approvals_before_merge: 0) }

          before do
            create(:ci_pipeline, project: project, sha: merge_request.diff_head_sha, ref: merge_request.source_branch, head_pipeline_of: merge_request)
          end

          it_behaves_like 'merge MR when checks pass'
        end

        context 'when pipeline has succeeded but required approvals are missing' do
          let_it_be(:project) { create(:project, :repository, approvals_before_merge: 1) }

          before do
            create(:ci_pipeline, :success, project: project, sha: merge_request.diff_head_sha, ref: merge_request.source_branch, head_pipeline_of: merge_request)
          end

          it_behaves_like 'merge MR when checks pass'
        end

        context 'when pipeline is active and required approvals are missing' do
          let_it_be(:project) { create(:project, :repository, approvals_before_merge: 1) }

          before do
            create(:ci_pipeline, project: project, sha: merge_request.diff_head_sha, ref: merge_request.source_branch, head_pipeline_of: merge_request)
          end

          it_behaves_like 'merge MR when checks pass'
        end

        context 'when pipeline has succeeded and approvals are given' do
          let_it_be(:project) { create(:project, :repository, approvals_before_merge: 1) }
          let_it_be(:approver) { create(:user) }
          let(:merge_request) { create(:merge_request_with_diffs, source_project: project, author: author, approval_users: [approver]) }

          before do
            create(:ci_pipeline, :success, project: project, sha: merge_request.diff_head_sha, ref: merge_request.source_branch, head_pipeline_of: merge_request)
          end

          it 'returns :failed' do
            merge_when_pipeline_succeeds

            expect(json_response).to eq('status' => 'failed')
          end
        end
      end

      context 'when auto merge has not been enabled yet' do
        it 'calls AutoMergeService#execute' do
          expect_next_instance_of(AutoMergeService) do |service|
            expect(service).to receive(:execute).with(merge_request, 'merge_when_checks_pass')
          end

          merge_when_pipeline_succeeds
        end
      end

      context 'when auto merge has already been enabled' do
        before do
          merge_request.update!(auto_merge_enabled: true, merge_user: user)
        end

        it 'calls AutoMergeService#update' do
          expect_next_instance_of(AutoMergeService) do |service|
            expect(service).to receive(:update).with(merge_request)
          end

          merge_when_pipeline_succeeds
        end
      end
    end
  end

  describe 'POST #rebase', feature_category: :code_review_workflow do
    def post_rebase
      post :rebase, params: { namespace_id: project.namespace, project_id: project, id: merge_request }
    end

    def expect_rebase_worker_for(user)
      allow(RebaseWorker).to receive(:with_status).and_return(RebaseWorker)
      expect(RebaseWorker).to receive(:perform_async).with(merge_request.id, user.id, false)
    end

    context 'when approvals are pending' do
      let(:project) { create(:project, :repository, approvals_before_merge: 1) }

      it 'returns 200' do
        expect_rebase_worker_for(viewer)

        post_rebase

        expect(response).to have_gitlab_http_status(:ok)
      end
    end
  end

  describe 'GET #discussions', feature_category: :dap_code_review do
    # The discussions schema doesn't list diff note fields, so a plain discussion note carries the finding.
    let!(:finding_note) do
      create(:discussion_note_on_merge_request, noteable: merge_request, project: project)
    end

    before do
      create(:duo_code_review_finding, note: finding_note, severity: :major, category: 'logic-error', depth: :standard)
    end

    it 'exposes the finding classification on its note' do
      get :discussions, params: { namespace_id: project.namespace, project_id: project, id: merge_request.iid }

      expect(response).to have_gitlab_http_status(:ok)
      expect(response).to match_response_schema('entities/discussions')
      expect(json_response.first['notes'].first['duo_code_review_finding'])
        .to eq('severity' => 'major', 'category' => 'logic-error', 'depth' => 'standard')
    end
  end

  describe 'GET #edit', feature_category: :code_review_workflow do
    render_views

    let(:params) do
      {
        namespace_id: project.namespace.to_param,
        project_id: project,
        id: merge_request.iid
      }
    end

    subject(:get_edit) { get :edit, params: params }

    context 'for default templates' do
      let(:selected_field) { 'data-default="Default"' }
      let(:files) { { '.gitlab/merge_request_templates/Default.md' => '' } }
      let(:project) { create(:project, :custom_repo, files: files) }

      context 'when a merge request description has content' do
        let(:merge_request) { create(:merge_request_with_diffs, source_project: project, author: author, description: 'An existing description') }

        it 'does not select a default template' do
          get_edit

          expect(response.body).not_to include(selected_field)
        end
      end

      context 'when a merge request description is blank' do
        let(:merge_request) { create(:merge_request_with_diffs, source_project: project, author: author, description: '') }

        context 'when a default template does not exist in the repository' do
          let(:project) { create(:project) }

          it 'does not select a default template' do
            get_edit

            expect(response.body).not_to include(selected_field)
          end
        end

        context 'when a default template exists in the repository' do
          it 'does not select a default template' do
            get_edit

            expect(response.body).not_to include(selected_field)
          end
        end
      end
    end
  end

  describe 'GET #license_scanning_reports', feature_category: :software_composition_analysis do
    let(:comparison_status) { { status: :parsed, data: { new_licenses: [], existing_licenses: [], removed_licenses: [] } } }
    let(:expected_response) { { "new_licenses" => [], "existing_licenses" => [], "removed_licenses" => [] } }
    let_it_be_with_reload(:merge_request) { create(:ee_merge_request, :with_cyclonedx_reports, source_project: project, author: author) }

    let(:params) do
      {
        namespace_id: project.namespace.to_param,
        project_id: project,
        id: merge_request.iid
      }
    end

    subject { get :license_scanning_reports, params: params, format: :json }

    before do
      stub_licensed_features(license_scanning: true)

      allow_next_found_instance_of(::MergeRequest) do |merge_request|
        allow(merge_request).to receive(:compare_reports)
                                  .with(::Ci::CompareLicenseScanningReportsService, viewer)
                                  .and_return(comparison_status)
      end
    end

    it_behaves_like 'license scanning report comparison', :with_cyclonedx_reports
    it_behaves_like 'authorize read pipeline'
  end

  describe 'GET #license_scanning_reports_collapsed', feature_category: :software_composition_analysis do
    let(:comparison_status) { { status: :parsed, data: { new_licenses: 0, existing_licenses: 0, removed_licenses: 0 } } }
    let(:comparison_status_extended) { { status: :parsed, data: { new_licenses: [], existing_licenses: [], removed_licenses: [] } } }
    let(:expected_response) { { "new_licenses" => 0, "existing_licenses" => 0, "removed_licenses" => 0 } }

    let_it_be_with_reload(:merge_request) { create(:ee_merge_request, :with_cyclonedx_reports, source_project: project, author: author) }

    let(:params) do
      {
        namespace_id: project.namespace.to_param,
        project_id: project,
        id: merge_request.iid
      }
    end

    subject { get :license_scanning_reports_collapsed, params: params, format: :json }

    before do
      stub_licensed_features(license_scanning: true)

      allow_next_found_instance_of(::MergeRequest) do |merge_request|
        allow(merge_request).to receive(:compare_reports)
                                  .with(
                                    ::Ci::CompareLicenseScanningReportsCollapsedService,
                                    viewer,
                                    'license_scanning',
                                    { additional_params: { license_check: false } }
                                  )
                                  .and_return(comparison_status)
      end
    end

    it_behaves_like 'license scanning report comparison', :with_cyclonedx_reports
    it_behaves_like 'authorize read pipeline'
  end

  describe 'GET #metrics_reports', feature_category: :code_testing do
    let_it_be_with_reload(:merge_request) { create(:ee_merge_request, :with_metrics_reports, source_project: project, author: author) }

    let(:params) do
      {
        namespace_id: project.namespace.to_param,
        project_id: project,
        id: merge_request.iid
      }
    end

    subject { get :metrics_reports, params: params, format: :json }

    before do
      allow_next_found_instance_of(::MergeRequest) do |instance|
        allow(instance).to receive(:compare_reports)
              .with(::Ci::CompareMetricsReportsService, viewer).and_return(comparison_status)
      end
    end

    it_behaves_like 'comparable report'
    it_behaves_like 'authorize read pipeline'
  end

  it_behaves_like DescriptionDiffActions do
    let_it_be(:project)  { create(:project, :small_repo, :public) }
    let_it_be(:issuable) { create(:merge_request, source_project: project) }
    let_it_be(:version_1) { create(:description_version, issuable.base_class_name.underscore.to_sym => issuable) }
    let_it_be(:version_2) { create(:description_version, issuable.base_class_name.underscore.to_sym => issuable) }
    let_it_be(:version_3) { create(:description_version, issuable.base_class_name.underscore.to_sym => issuable) }
  end
end
