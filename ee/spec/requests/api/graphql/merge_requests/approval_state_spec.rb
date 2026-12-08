# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.project.mergeRequest.approvalState', feature_category: :source_code_management do
  include GraphqlHelpers

  let_it_be_with_refind(:current_user) { create(:user) }

  context 'when requesting information about approval state' do
    let_it_be_with_refind(:user) { create(:user) }
    let_it_be_with_refind(:group) { create(:group) }
    let_it_be_with_refind(:project) { create(:project, :public, :repository, group: group) }
    let_it_be_with_refind(:merge_request) { create(:merge_request, source_project: project) }

    let_it_be_with_refind(:fields) do
      <<~QUERY
        approvalState {
          approvalRulesOverwritten
          rules {
            id
            name
            type
            approvalsRequired
            approved
            containsHiddenGroups
            overridden
            section
            eligibleApprovers {
              id
            }
            users {
              nodes {
                id
              }
            }
            sourceRule {
              id
            }
            approvedBy {
              nodes {
                id
              }
            }
            groups {
              nodes {
                id
              }
            }
            commentedBy {
              nodes {
                id
              }
            }
          }
          invalidApproversRules {
            id
          }
          suggestedApprovers {
            nodes {
              id
            }
          }
        }
      QUERY
    end

    let(:query) do
      graphql_query_for(
        :project,
        { full_path: project.full_path },
        query_graphql_field(
          :merge_request,
          { iid: merge_request.iid.to_s },
          fields
        )
      )
    end

    let(:approval_state) do
      graphql_data_at(:project,
        :merge_request,
        :approval_state)
    end

    before do
      merge_request.reviewers << user
    end

    describe 'granular token authorization' do
      let!(:approval_rule) { create(:approval_merge_request_rule, merge_request: merge_request) }

      before do
        stub_licensed_features(merge_request_approvers: true)
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL',
        [:read_project, :read_merge_request, :read_approval_rule] do
        let(:user) { create(:user, developer_of: project) }
        let(:boundary_object) { project }
        let(:query) do
          graphql_query_for(
            :project,
            { full_path: project.full_path },
            query_graphql_field(:merge_request, { iid: merge_request.iid.to_s },
              'approvalState { rules { id } }')
          )
        end

        let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
      end

      context 'when the rule comes from an approval policy' do
        let!(:approval_rule) do
          policy_configuration = create(:security_orchestration_policy_configuration, project: project)

          create(:approval_merge_request_rule, merge_request: merge_request, report_type: :scan_finding,
            orchestration_policy_idx: 0, security_orchestration_policy_configuration: policy_configuration,
            scan_result_policy_read: create(:scan_result_policy_read,
              security_orchestration_policy_configuration: policy_configuration))
        end

        it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
          [:read_project, :read_merge_request, :read_approval_rule] do
          let(:user) { create(:user, developer_of: project) }
          let(:boundary_object) { project }
          let(:query) do
            graphql_query_for(
              :project,
              { full_path: project.full_path },
              query_graphql_field(:merge_request, { iid: merge_request.iid.to_s },
                'approvalState { rules { scanResultPolicies { name } } }')
            )
          end

          let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
          let(:skipped_data_path) do
            [:project, :merge_request, :approval_state, :rules, 0, :scan_result_policies, 0, :name]
          end

          before do
            project.update!(visibility_level: Gitlab::VisibilityLevel::PRIVATE)
          end
        end
      end
    end

    context 'when no approval rule is set to the MR' do
      it 'returns null data' do
        post_graphql(query)

        expect(approval_state).to eq(
          'approvalRulesOverwritten' => false,
          'invalidApproversRules' => [],
          'rules' => [],
          'suggestedApprovers' => {
            'nodes' => []
          }
        )
      end
    end

    context 'when the MR has approval rules configured' do
      let(:code_owner_rule) { create(:code_owner_rule, merge_request: merge_request) }

      before do
        stub_licensed_features(merge_request_approvers: true)
        code_owner_rule.users << user
      end

      it 'returns appropriate data' do
        post_graphql(query)

        expect(approval_state).to match a_hash_including(
          'approvalRulesOverwritten' => false,
          'invalidApproversRules' => [],
          'rules' => contain_exactly(
            a_graphql_entity_for(
              code_owner_rule, :name,
              'approvalsRequired' => 0,
              'approved' => true,
              'approvedBy' => { 'nodes' => [] },
              'commentedBy' => { 'nodes' => [] },
              'containsHiddenGroups' => false,
              'eligibleApprovers' => contain_exactly(a_graphql_entity_for(user)),
              'groups' => { 'nodes' => [] },
              'overridden' => false,
              'section' => 'codeowners',
              'sourceRule' => nil,
              'type' => 'CODE_OWNER',
              'users' => { 'nodes' => contain_exactly(a_graphql_entity_for(user)) }
            )
          ),
          'suggestedApprovers' => {
            'nodes' => contain_exactly(a_graphql_entity_for(user))
          }
        )
      end

      context 'when there are commented approvers' do
        before do
          create(
            :diff_note_on_merge_request,
            author: user,
            noteable: merge_request,
            project: merge_request.project
          )
        end

        it 'returns appropriate data' do
          post_graphql(query)

          expect(approval_state).to match a_hash_including(
            'rules' => contain_exactly(
              a_graphql_entity_for(
                code_owner_rule,
                'commentedBy' => {
                  'nodes' => contain_exactly(a_graphql_entity_for(user))
                }
              )
            )
          )
        end
      end
    end

    context 'when a section has multiple code owner patterns' do
      let(:fields) do
        <<~QUERY
          approvalsRequired
          approvalsLeft
          groupedApprovalsRequired
          groupedApprovalsLeft
          approvalState {
            rules {
              name
              patterns
            }
          }
        QUERY
      end

      let(:merge_request_data) { graphql_data_at(:project, :merge_request) }

      before do
        stub_licensed_features(merge_request_approvers: true, code_owner_approval_required: true)

        create(:protected_branch,
          project: project, name: merge_request.target_branch, code_owner_approval_required: true)
        create(:code_owner_rule, merge_request: merge_request, name: '*.vue', section: 'Frontend', users: [user])
        create(:code_owner_rule, merge_request: merge_request, name: '*.js', section: 'Frontend', users: [user])
      end

      it 'combines the patterns into one rule and counts the section once' do
        post_graphql(query)

        expect(approval_state['rules']).to contain_exactly(
          a_hash_including('name' => 'Frontend', 'patterns' => contain_exactly('*.vue', '*.js'))
        )
        expect(merge_request_data).to include(
          'approvalsRequired' => 2,
          'approvalsLeft' => 2,
          'groupedApprovalsRequired' => 1,
          'groupedApprovalsLeft' => 1
        )
      end
    end

    context 'when there are invalid approvers rules' do
      let!(:invalid_approvers_rule) do
        create(
          :approval_merge_request_rule,
          merge_request: merge_request,
          approvals_required: 1
        )
      end

      before do
        stub_licensed_features(merge_request_approvers: true)
      end

      it 'returns appropriate data' do
        post_graphql(query)

        expect(approval_state).to match a_hash_including(
          'invalidApproversRules' => [
            a_graphql_entity_for(invalid_approvers_rule)
          ]
        )
      end
    end

    context 'when the Coverage-Check rule blocks the merge request' do
      let(:fields) do
        <<~QUERY
          approvalState {
            rules {
              blockageReason {
                reason
                coverage
                threshold
                baseCoverage
              }
            }
          }
        QUERY
      end

      before do
        stub_licensed_features(merge_request_approvers: true)

        create(:report_approver_rule, :code_coverage,
          merge_request: merge_request, approvals_required: 1, coverage_minimum_threshold: 80.0, users: [user])

        head_pipeline = create(:ci_pipeline, :success, project: project, ref: merge_request.source_branch)
        create(:ci_build, :success, pipeline: head_pipeline, coverage: 70.0)
        merge_request.update!(head_pipeline: head_pipeline)
      end

      it 'returns the blockage reason' do
        post_graphql(query)

        expect(approval_state['rules']).to contain_exactly(
          'blockageReason' => {
            'reason' => 'BELOW_THRESHOLD',
            'coverage' => 70.0,
            'threshold' => 80.0,
            'baseCoverage' => nil
          }
        )
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_project, :read_merge_request, :read_approval_rule] do
        let(:user) { create(:user, developer_of: project) }
        let(:boundary_object) { project }
        let(:skipped_data_path) { [:project, :merge_request, :approval_state, :rules, 0, :blockage_reason] }
        let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

        before do
          # A public project grants a token without scopes anonymous read access, which would mask the denial.
          project.update!(visibility_level: Gitlab::VisibilityLevel::PRIVATE)
        end
      end
    end
  end
end
