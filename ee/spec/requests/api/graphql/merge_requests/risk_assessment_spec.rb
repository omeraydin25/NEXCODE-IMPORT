# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.project.mergeRequest.riskAssessment', feature_category: :dap_code_review do
  include GraphqlHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, :repository, group: group) }
  let_it_be(:merge_request) { create(:merge_request, source_project: project) }
  let_it_be(:current_user) { create(:user, developer_of: project) }

  let(:fields) do
    <<~QUERY
      riskAssessment {
        id
        status
        riskLevel
        changedFilesCount
        assessedFilesCount
        headSha
        stale
        createdAt
        completedAt
        duoWorkflowId
        areaResults {
          name
          layer
          status
          riskLevel
          assessedRiskLevel
          minimumLevel
          filesCount
          reason
        }
        criteriaFiles {
          layer
          commitSha
          webPath
        }
      }
    QUERY
  end

  let(:query) do
    graphql_query_for(
      :project,
      { full_path: project.full_path },
      query_graphql_field(:merge_request, { iid: merge_request.iid.to_s }, fields)
    )
  end

  let(:risk_assessment_response) do
    graphql_data_at(:project, :merge_request, :risk_assessment)
  end

  before do
    allow(::Gitlab::Duo::RiskAssessment).to receive(:available?).and_return(true)
  end

  context 'when risk assessment is available' do
    it 'resolves the placeholder assessment' do
      post_graphql(query, current_user: current_user)

      expect(risk_assessment_response).to match a_hash_including(
        'id' => "gid://gitlab/MergeRequests::RiskAssessment/#{merge_request.id}",
        'status' => 'COMPLETED',
        'riskLevel' => 'HIGH',
        'changedFilesCount' => 5,
        'assessedFilesCount' => 4,
        'headSha' => merge_request.diff_head_sha,
        'stale' => false,
        'createdAt' => merge_request.updated_at.iso8601,
        'completedAt' => merge_request.updated_at.iso8601,
        'duoWorkflowId' => nil
      )
    end

    it 'resolves the placeholder areas' do
      post_graphql(query, current_user: current_user)

      expect(risk_assessment_response['areaResults']).to eq([
        {
          'name' => 'database', 'layer' => 'PROJECT',
          'status' => 'ASSESSED', 'riskLevel' => 'HIGH', 'assessedRiskLevel' => 'MEDIUM', 'minimumLevel' => 'HIGH',
          'filesCount' => 2, 'reason' => 'Adds a NOT NULL column to a large table.'
        },
        {
          'name' => 'frontend', 'layer' => 'PROJECT',
          'status' => 'SKIPPED', 'riskLevel' => nil, 'assessedRiskLevel' => nil, 'minimumLevel' => nil,
          'filesCount' => nil, 'reason' => "Invalid area: 'rubric' is missing."
        }
      ])
    end

    it 'resolves the placeholder rule sources' do
      post_graphql(query, current_user: current_user)

      expect(risk_assessment_response['criteriaFiles']).to eq([
        {
          'layer' => 'PROJECT',
          'commitSha' => merge_request.diff_head_sha,
          'webPath' => "/#{project.full_path}/-/blob/#{merge_request.diff_head_sha}/" \
            '.gitlab/duo/mr-risk-assessment-criteria.yaml'
        }
      ])
    end

    context 'when the merge request has no diff yet' do
      before do
        MergeRequest.where(id: merge_request.id).update_all(latest_merge_request_diff_id: nil)
        MergeRequestDiff.where(merge_request_id: merge_request.id).delete_all
      end

      it 'resolves a blank head commit without calling Gitaly' do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil
        expect(risk_assessment_response['headSha']).to eq(::Gitlab::Git::SHA1_BLANK_SHA)
      end
    end
  end

  context 'when risk assessment is not available' do
    before do
      allow(::Gitlab::Duo::RiskAssessment).to receive(:available?).and_return(false)
    end

    it 'returns null' do
      post_graphql(query, current_user: current_user)

      expect(risk_assessment_response).to be_nil
    end
  end

  describe 'querying a list of merge requests' do
    let_it_be(:other_merge_request) { create(:merge_request, :unique_branches, source_project: project) }

    let(:query) do
      graphql_query_for(
        :project,
        { full_path: project.full_path },
        query_graphql_field(:merge_requests, {}, "nodes { riskAssessment { #{risk_assessment_fields} } }")
      )
    end

    let(:risk_assessments) do
      graphql_data_at(:project, :merge_requests, :nodes).pluck('riskAssessment')
    end

    context 'when the query asks only for the overall level' do
      let(:risk_assessment_fields) { 'riskLevel' }

      it 'resolves the assessment of each merge request' do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil
        expect(risk_assessments).to match_array([{ 'riskLevel' => 'HIGH' }, { 'riskLevel' => 'HIGH' }])
      end
    end

    context 'when the query asks for the area results' do
      let(:risk_assessment_fields) { 'areaResults { name }' }

      it 'returns an error' do
        post_graphql(query, current_user: current_user)

        expect_graphql_errors_to_include(
          '"areaResults" field can be requested only for 1 MergeRequestRiskAssessment(s) at a time.'
        )
      end
    end
  end

  describe 'N+1 queries for a list of merge requests from several projects' do
    let_it_be(:catalog_item) { create(:ai_catalog_item, :risk_assessment_v1) }
    let_it_be(:list_group) { create(:group) }
    let_it_be(:list_user) { create(:user, developer_of: list_group) }

    let(:query) do
      graphql_query_for(
        :group,
        { full_path: list_group.full_path },
        query_graphql_field(
          :merge_requests, {}, 'nodes { riskAssessment { riskLevel headSha criteriaFiles { webPath } } }'
        )
      )
    end

    before do
      # Call the real check, so that the preloads of its project settings and flows are exercised.
      allow(::Gitlab::Duo::RiskAssessment).to receive(:available?).and_call_original
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)

      stub_feature_flags(duo_mr_risk_assessment: true)
    end

    def create_project_with_merge_request
      list_project = create(:project, :repository, group: list_group)
      list_project.project_setting.update!(duo_foundational_flows_enabled: true)
      create(:ai_catalog_enabled_foundational_flow, :for_project, project: list_project, catalog_item: catalog_item)

      create(:merge_request, source_project: list_project)
    end

    it 'does not scale with the number of projects' do
      create_project_with_merge_request

      post_graphql(query, current_user: list_user) # warm up to prevent undeterministic counts
      control = ActiveRecord::QueryRecorder.new(skip_cached: false) { post_graphql(query, current_user: list_user) }

      expect(graphql_data_at(:group, :merge_requests, :nodes, :risk_assessment, :risk_level)).to eq(['HIGH'])

      added_projects = 2
      added_projects.times { create_project_with_merge_request }

      # The cascading duo_foundational_flows_enabled setting still reads its locked ancestor once per project.
      expect { post_graphql(query, current_user: list_user) }
        .not_to exceed_all_query_limit(control).with_threshold(added_projects)
      expect(graphql_data_at(:group, :merge_requests, :nodes, :risk_assessment, :risk_level)).to eq(%w[HIGH HIGH HIGH])
    end
  end

  describe 'granular PAT authorization' do
    let(:user) { current_user }
    let(:boundary_object) { project }

    context 'when querying the RiskAssessmentType child type' do
      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_merge_request] do
        let(:query) do
          graphql_query_for(:merge_request, { id: global_id_of(merge_request) }, 'riskAssessment { riskLevel }')
        end

        let(:request) { post_graphql(query, current_user: user, token: { personal_access_token: pat }) }
        let(:skipped_data_path) { %i[merge_request risk_assessment] }
      end
    end

    context 'when querying the AreaResultType child type' do
      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_merge_request] do
        let(:query) do
          graphql_query_for(:merge_request, { id: global_id_of(merge_request) },
            'riskAssessment { areaResults { name } }')
        end

        let(:request) { post_graphql(query, current_user: user, token: { personal_access_token: pat }) }
        let(:skipped_data_path) { %i[merge_request risk_assessment area_results] }
      end
    end

    context 'when querying the CriteriaFileType child type' do
      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_merge_request] do
        let(:query) do
          graphql_query_for(
            :merge_request, { id: global_id_of(merge_request) },
            'riskAssessment { criteriaFiles { commitSha } }')
        end

        let(:request) { post_graphql(query, current_user: user, token: { personal_access_token: pat }) }
        let(:skipped_data_path) { %i[merge_request risk_assessment criteria_files] }
      end
    end
  end
end
