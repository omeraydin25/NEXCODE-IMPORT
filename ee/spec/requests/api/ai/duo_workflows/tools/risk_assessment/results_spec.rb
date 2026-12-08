# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Ai::DuoWorkflows::Tools::RiskAssessment::Results, :with_current_organization,
  feature_category: :dap_code_review do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:foundational_flow) { Ai::Catalog::FoundationalFlow.risk_assessment_v1 }
  let_it_be(:organization) { create(:common_organization) }
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, :repository, group: group) }
  let_it_be(:user) { create(:user, maintainer_of: project) }
  let_it_be(:oauth_app) { create(:doorkeeper_application) }
  let_it_be(:scopes) { ::Gitlab::Auth::AI_WORKFLOW_SCOPES + ['api'] + ["user:#{user.id}"] }
  let_it_be(:service_account) do
    create(:user, :service_account,
      composite_identity_enforced: true,
      organization: organization,
      provisioned_by_group: group
    )
  end

  let_it_be(:catalog_item) do
    create(:ai_catalog_item, :flow, :public, foundational_flow_reference: 'risk_assessment/v1')
  end

  let_it_be(:parent_item_consumer) do
    create(:ai_catalog_item_consumer, item: catalog_item, group: group, service_account: service_account)
  end

  let_it_be(:child_item_consumer) do
    create(:ai_catalog_item_consumer, item: catalog_item, project: project, parent_item_consumer: parent_item_consumer)
  end

  let_it_be(:token) do
    create(:oauth_access_token,
      organization: organization,
      application: oauth_app,
      resource_owner: service_account,
      expires_in: 1.hour,
      scopes: scopes
    )
  end

  before_all do
    group.add_developer(user)
    project.add_developer(service_account)
  end

  before do
    stub_licensed_features(ai_features: true)
    # The flow's own enablement path gates on the project's root namespace, not
    # the project itself, so the flag must be stubbed for the group here too.
    stub_feature_flags(duo_mr_risk_assessment: group)
  end

  describe 'POST /ai/duo_workflows/tools/risk_assessment/results' do
    let_it_be(:merge_request) { create(:merge_request, source_project: project) }

    let_it_be(:workflow) do
      create(
        :duo_workflows_workflow,
        project: project,
        user: user,
        merge_request: merge_request,
        workflow_definition: 'risk_assessment/v1'
      )
    end

    let(:path) { '/ai/duo_workflows/tools/risk_assessment/results' }
    let(:areas) do
      [
        { name: 'db', level: 'high', reason: 'db/migrate/20261124_drop_column.rb drops a column.' },
        { name: 'docs', level: 'low', reason: 'doc/user/index.md: wording only.' }
      ]
    end

    let(:params) do
      {
        project_id: project.id,
        merge_request_iid: merge_request.iid,
        diff_sha: merge_request.diff_head_sha,
        workflow_id: workflow.id,
        areas: areas
      }
    end

    subject(:submit) { post api(path, user, oauth_access_token: token), params: params, as: :json }

    shared_examples 'a rejected payload' do
      it 'returns bad request' do
        submit

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to include(error) if defined?(error)
      end
    end

    context 'when successful' do
      it 'accepts the assessment results' do
        submit

        expect(response).to have_gitlab_http_status(:no_content)
        expect(response.body).to be_empty
      end
    end

    context 'with missing params' do
      %i[project_id merge_request_iid workflow_id diff_sha areas].each do |param|
        context "when #{param} is missing" do
          let(:params) { super().except(param) }

          it_behaves_like 'a rejected payload'
        end
      end
    end

    context 'with blank params' do
      context 'when areas is null or empty' do
        where(:param, :value, :error) do
          :areas    | nil |  'areas is empty'
          :areas    | []  |  'areas is empty'
          :diff_sha | nil |  'diff_sha is empty'
          :diff_sha | ''  |  'diff_sha is empty'
        end

        with_them do
          let(:params) { super().merge(param => value) }

          it_behaves_like 'a rejected payload'
        end
      end
    end

    context 'with invalid areas' do
      where(:case_name, :areas) do
        [
          ['an area name over 255 characters', [{ name: 'a' * 256, level: 'low', reason: 'x' }]],
          ['an empty area name', [{ name: '', level: 'low', reason: 'x' }]],
          ['a null area name', [{ name: nil, level: 'low', reason: 'x' }]],
          ['an unknown risk level', [{ name: 'db', level: 'severe', reason: 'x' }]],
          ['a missing risk level', [{ name: 'db', reason: 'x' }]],
          ['a null risk level', [{ name: 'db', level: nil, reason: 'x' }]],
          ['a reason over 1024 characters', [{ name: 'db', level: 'low', reason: 'r' * 1025 }]],
          ['an empty reason', [{ name: 'db', level: 'low', reason: '' }]],
          ['more than 1000 areas', Array.new(1001) { |i| { name: "area-#{i}", level: 'low', reason: 'x' } }]
        ]
      end

      with_them do
        it_behaves_like 'a rejected payload'
      end
    end

    context 'when diff_sha is not a full 40- or 64-character sha' do
      where(:diff_sha) { ['abc123', 'A' * 64, 'a' * 50] }

      with_them do
        let(:params) { super().merge(diff_sha: diff_sha) }

        it 'returns bad request' do
          submit

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['error']).to eq('diff_sha is invalid')
        end
      end
    end

    context 'when project is not found' do
      let(:params) { super().merge(project_id: non_existing_record_id) }

      it 'returns not found' do
        submit

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when merge request is not found' do
      let(:params) { super().merge(merge_request_iid: non_existing_record_id) }

      it 'returns not found' do
        submit

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when workflow is not found' do
      let(:params) { super().merge(workflow_id: non_existing_record_id) }

      it 'returns not found' do
        submit

        expect(response).to have_gitlab_http_status(:not_found)
        expect(json_response['message']).to eq('404 Not found')
      end
    end

    context 'when workflow belongs to another merge request' do
      let_it_be(:other_workflow) do
        create(
          :duo_workflows_workflow,
          project: project,
          user: user,
          merge_request: create(:merge_request, :unique_branches, source_project: project),
          workflow_definition: 'risk_assessment/v1'
        )
      end

      let(:params) { super().merge(workflow_id: other_workflow.id) }

      it 'returns not found' do
        submit

        expect(response).to have_gitlab_http_status(:not_found)
        expect(json_response['message']).to eq('404 Not found')
      end
    end

    context 'when user is not authenticated' do
      it 'returns unauthorized' do
        post api(path), params: params

        expect(response).to have_gitlab_http_status(:unauthorized)
      end
    end

    context 'when called without composite identity' do
      it 'returns forbidden' do
        post api(path, user), params: params

        expect(response).to have_gitlab_http_status(:forbidden)
        expect(json_response['message']).to eq(
          '403 Forbidden - This endpoint can only be accessed by Duo Workflow Service'
        )
      end
    end

    context 'when service account does not match the resolved flow service account' do
      let_it_be(:mismatched_service_account) do
        create(:user, :service_account, organization: organization)
      end

      let_it_be(:mismatched_token) do
        create(:oauth_access_token,
          organization: organization,
          application: oauth_app,
          resource_owner: mismatched_service_account,
          expires_in: 1.hour,
          scopes: ::Gitlab::Auth::AI_WORKFLOW_SCOPES + ['api'] + ["user:#{user.id}"]
        )
      end

      before_all do
        project.add_developer(mismatched_service_account)
      end

      it 'returns forbidden' do
        post api(path, user, oauth_access_token: mismatched_token), params: params

        expect(response).to have_gitlab_http_status(:forbidden)
        expect(json_response['message']).to eq(
          '403 Forbidden - This endpoint can only be accessed by Duo Workflow Service'
        )
      end
    end

    context 'when the flow is not registered for the project' do
      let_it_be(:unregistered_service_account) do
        create(:user, :service_account, composite_identity_enforced: true, organization: organization)
      end

      let_it_be(:unregistered_token) do
        create(:oauth_access_token,
          organization: organization,
          application: oauth_app,
          resource_owner: unregistered_service_account,
          expires_in: 1.hour,
          scopes: ::Gitlab::Auth::AI_WORKFLOW_SCOPES + ['api'] + ["user:#{user.id}"]
        )
      end

      before_all do
        project.add_developer(unregistered_service_account)
      end

      it 'returns forbidden' do
        post api(path, user, oauth_access_token: unregistered_token), params: params

        expect(response).to have_gitlab_http_status(:forbidden)
        expect(json_response['message']).to eq(
          '403 Forbidden - This endpoint can only be accessed by Duo Workflow Service'
        )
      end
    end

    context 'when service account matches the resolved flow service account' do
      it 'processes the request' do
        submit

        expect(response).to have_gitlab_http_status(:no_content)
      end
    end
  end
end
