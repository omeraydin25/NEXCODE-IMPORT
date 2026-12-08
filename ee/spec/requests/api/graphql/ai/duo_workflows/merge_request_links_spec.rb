# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Duo Agent Platform session <-> merge request links', feature_category: :duo_agent_platform do
  include GraphqlHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, :repository, group: group) }
  let_it_be(:public_project) { create(:project, :public, :repository) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:workflow) { create(:duo_workflows_workflow, project: project, user: user) }

  # The merge request we start the traversal from, and a second one the session created.
  let_it_be(:source_artifact) { create(:merge_request, source_project: project) }
  let_it_be(:other_artifact) { create_artifact(project) }

  def create_artifact(project)
    create(:merge_request, source_project: project, source_branch: generate(:branch), target_branch: 'master')
  end

  it_behaves_like 'a GraphQL API for Duo Agent Platform session links', artifact: :merge_request

  context 'when querying the reviewers of the merge requests a session links' do
    def create_reviewed_link
      merge_request = create_artifact(project)
      merge_request.update!(reviewers: [create(:user)])
      create(:duo_workflows_workflow_merge_request, workflow: workflow, merge_request: merge_request,
        link_type: :created)
    end

    before_all do
      create_reviewed_link
    end

    let(:query) do
      graphql_query_for(:duo_workflow_workflows, { workflow_id: workflow.to_global_id.to_s }, <<~GRAPHQL)
        nodes {
          mergeRequestLinks {
            nodes {
              mergeRequest {
                id
                reviewers(first: 1) { nodes { id } }
              }
            }
          }
        }
      GRAPHQL
    end

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
        allow(authorizer).to receive(:allowed_to_use?).and_return(true)
      end
    end

    it 'does not N+1 on the reviewers' do
      post_graphql(query, current_user: user)
      control = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: user) }
      expect(graphql_errors).to be_nil

      2.times { create_reviewed_link }

      expect { post_graphql(query, current_user: user) }.not_to exceed_query_limit(control)
      expect(graphql_data_at(:duo_workflow_workflows, :nodes, 0, :merge_request_links, :nodes).size).to eq(3)
    end
  end
end
