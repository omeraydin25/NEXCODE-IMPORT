# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'MergeRequestReviewer', feature_category: :code_review_workflow do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:user) }

  context 'when requesting information about MR interactions' do
    let_it_be(:user) { create(:user) }
    let_it_be(:project) { create(:project, :public) }
    let_it_be(:merge_request) { create(:merge_request, source_project: project) }

    let(:query) do
      graphql_query_for(
        :project,
        { full_path: project.full_path },
        query_graphql_field(
          :merge_request,
          { iid: merge_request.iid.to_s },
          query_nodes(
            :reviewers,
            "mergeRequestInteraction { #{all_graphql_fields_for('UserMergeRequestInteraction')} }"
          )
        )
      )
    end

    let(:interaction) do
      graphql_data_at(:project,
        :merge_request,
        :reviewers,
        :nodes, 0,
        :merge_request_interaction)
    end

    before do
      merge_request.reviewers << user
    end

    context 'when the user does not have any applicable rules' do
      it 'returns null data' do
        post_graphql(query)

        expect(interaction).to include(
          'applicableApprovalRules' => []
        )
      end
    end

    context 'when the user has interacted' do
      let(:rule) { create(:code_owner_rule, merge_request: merge_request) }

      before do
        stub_licensed_features(merge_request_approvers: true)
        rule.users << user
      end

      it 'returns appropriate data' do
        the_rule = a_graphql_entity_for(
          rule, :name,
          'type' => 'CODE_OWNER',
          'approvalsRequired' => 0,
          'approved' => true,
          'containsHiddenGroups' => false,
          'overridden' => false,
          'section' => 'codeowners',
          'sourceRule' => nil
        )

        post_graphql(query)

        expect(interaction['applicableApprovalRules'].first).to match the_rule
      end
    end
  end

  context 'when requesting the last GitLab Duo Code Review level for a list of merge requests' do
    let_it_be(:project) { create(:project, :public, :repository, developers: current_user) }
    let_it_be(:duo_bot) { create(:user, :duo_code_review_bot) }

    let(:query) do
      graphql_query_for(
        :project,
        { full_path: project.full_path },
        query_nodes(
          :merge_requests,
          query_nodes(:reviewers, 'mergeRequestInteraction { duoCodeReviewLastLevel }')
        )
      )
    end

    let(:interactions) do
      graphql_data_at(:project, :merge_requests, :nodes, :reviewers, :nodes, :merge_request_interaction)
    end

    def create_merge_request_with_duo_bot
      create(:merge_request, :unique_branches, source_project: project).tap { |mr| mr.reviewers << duo_bot }
    end

    def create_workflow(merge_request, flow_id, **attributes)
      create(:duo_workflows_workflow, project: project, user: current_user, merge_request: merge_request,
        workflow_definition: ::Ai::Catalog::FoundationalFlow.code_review_v1.foundational_flow_reference,
        flow_metadata_json: { flow_id: flow_id }.to_json, **attributes)
    end

    it 'does not run more queries for more merge requests', :use_sql_query_cache, :aggregate_failures do
      create_workflow(create_merge_request_with_duo_bot, 'code_review')
      post_graphql(query, current_user: current_user) # warm up

      control = ActiveRecord::QueryRecorder.new(skip_cached: false) { post_graphql(query, current_user: current_user) }

      create_merge_request_with_duo_bot
      create_workflow(create_merge_request_with_duo_bot, nil)
      create_merge_request_with_duo_bot.tap do |merge_request|
        create_workflow(merge_request, 'standard_code_review')
        create_workflow(merge_request, 'code_review', messaging_callback_context: { 'adapter' => 'gitlab_duo_note' })
        create_workflow(merge_request, 'developer', workflow_definition: 'developer/v1')
      end

      expect { post_graphql(query, current_user: current_user) }.not_to exceed_all_query_limit(control)
      expect(interactions.pluck('duoCodeReviewLastLevel')).to match_array(['LITE', nil, nil, 'STANDARD'])
    end

    it 'returns no level to users who cannot update the merge request' do
      create_workflow(create_merge_request_with_duo_bot, 'code_review')

      post_graphql(query)

      expect(interactions).to contain_exactly({ 'duoCodeReviewLastLevel' => nil })
    end
  end
end
