# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Commit.agentSessions', feature_category: :source_code_management do
  include GraphqlHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, :small_repo, group: group) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:other_member) { create(:user, developer_of: project) }

  # The viewer owns `workflow` and `other_workflow`; `foreign_workflow` belongs to another member.
  let_it_be(:workflow) { create(:duo_workflows_workflow, project: project, user: user) }
  let_it_be(:other_workflow) { create(:duo_workflows_workflow, project: project, user: user) }
  let_it_be(:foreign_workflow) { create(:duo_workflows_workflow, project: project, user: other_member) }

  let_it_be(:plain_commit) { project.commit }
  let_it_be(:single_session_commit) { commit_with_sessions('single', workflow) }
  let_it_be(:squashed_commit) { commit_with_sessions('squashed', workflow, other_workflow, foreign_workflow) }
  let_it_be(:unresolvable_commit) do
    commit_with_trailers('unresolvable', [
      session_url(non_existing_record_id),
      "https://example.com/#{project.full_path}/-/automate/agent-sessions/#{workflow.id}"
    ])
  end

  let(:current_user) { user }
  let(:commit) { single_session_commit }

  let(:query) do
    graphql_query_for(:project, { full_path: project.full_path },
      query_graphql_field(:repository, {},
        query_graphql_field(:commit, { ref: commit.sha }, agent_sessions_fields)))
  end

  def agent_sessions_fields(args = {})
    query_graphql_field(:agent_sessions, args, 'count nodes { id webPath }')
  end

  def session_url(id)
    "#{Gitlab.config.gitlab.url}/#{project.full_path}/-/automate/agent-sessions/#{id}"
  end

  def commit_with_sessions(name, *workflows)
    commit_with_trailers(name, workflows.map { |workflow| session_url(workflow.id) })
  end

  # @note Commits through Gitaly so the trailers are read the way production reads them.
  def commit_with_trailers(name, values)
    trailers = values.map { |value| "Duo-Session: #{value}" }.join("\n")
    sha = project.repository.create_file(
      user, "#{name}.txt", name,
      message: "Add #{name}\n\n#{trailers}\n", branch_name: project.default_branch
    )
    project.repository.commit(sha)
  end

  before_all do
    project.project_setting.update!(duo_features_enabled: true, dap_session_tracking_enabled: true)
  end

  before do
    stub_licensed_features(ai_workflows: true)
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
    allow_any_instance_of(User).to receive(:allowed_to_use?).and_return(true) # rubocop:disable RSpec/AnyInstanceOf -- current_user identity differs across the request
  end

  subject(:agent_sessions) do
    post_graphql(query, current_user: current_user)

    graphql_data_at(:project, :repository, :commit, :agent_sessions)
  end

  def session_node(workflow)
    {
      'id' => workflow.to_global_id.to_s,
      'webPath' => "/#{workflow.project.full_path}/-/automate/agent-sessions/#{workflow.id}"
    }
  end

  it 'returns the session named by the trailer' do
    expect(agent_sessions).to eq('count' => 1, 'nodes' => [session_node(workflow)])
    expect(graphql_errors).to be_nil
  end

  context 'when the commit has no trailer' do
    let(:commit) { plain_commit }

    it 'returns an empty connection' do
      expect(agent_sessions).to eq('count' => 0, 'nodes' => [])
    end
  end

  context 'when the trailers do not resolve to a session on this instance' do
    let(:commit) { unresolvable_commit }

    it 'returns an empty connection' do
      expect(agent_sessions).to eq('count' => 0, 'nodes' => [])
    end
  end

  context 'when the commit carries several trailers' do
    let(:commit) { squashed_commit }

    it 'returns only the sessions the viewer can read, with a matching count' do
      expect(agent_sessions['count']).to eq(2)
      expect(agent_sessions['nodes']).to contain_exactly(session_node(workflow), session_node(other_workflow))
    end

    context 'when the page is smaller than the readable sessions' do
      let(:query) do
        graphql_query_for(:project, { full_path: project.full_path },
          query_graphql_field(:repository, {},
            query_graphql_field(:commit, { ref: commit.sha }, agent_sessions_fields(first: 1))))
      end

      it 'counts every readable session and returns one node', :aggregate_failures do
        expect(agent_sessions['count']).to eq(2)
        expect(agent_sessions['nodes'].size).to eq(1)
        expect([session_node(workflow), session_node(other_workflow)]).to include(agent_sessions['nodes'].first)
      end
    end

    context 'when the viewer can read none of the sessions' do
      let(:current_user) { create(:user, developer_of: project) }

      it 'returns an empty connection' do
        expect(agent_sessions).to eq('count' => 0, 'nodes' => [])
      end
    end
  end

  context 'when the commit_agent_sessions feature flag is disabled for the viewer' do
    before do
      stub_feature_flags(commit_agent_sessions: false)
    end

    it 'returns an empty connection' do
      expect(agent_sessions).to eq('count' => 0, 'nodes' => [])
    end

    it 'does not count towards the request limit' do
      stub_const('EE::Types::Repositories::CommitType::MAX_AGENT_SESSIONS_PER_REQUEST', 0)

      expect(agent_sessions).to eq('count' => 0, 'nodes' => [])
      expect(graphql_errors).to be_nil
    end
  end

  context 'when session tracking is disabled for the project' do
    before do
      # Reverted by the example transaction; `before_all` enabled it for the file.
      project.project_setting.update!(dap_session_tracking_enabled: false)
    end

    it 'returns an empty connection' do
      expect(agent_sessions).to eq('count' => 0, 'nodes' => [])
    end
  end

  context 'when several commits are queried' do
    def query_for(*commits)
      aliased = commits.each_with_index.map do |c, index|
        "commit#{index}: #{query_graphql_field(:commit, { ref: c.sha }, agent_sessions_fields)}"
      end

      graphql_query_for(:project, { full_path: project.full_path },
        query_graphql_field(:repository, {}, aliased.join("\n")))
    end

    it 'loads and authorizes the sessions of all commits without extra queries per commit or session' do
      post_graphql(query_for(single_session_commit), current_user: current_user) # warm up
      control = ActiveRecord::QueryRecorder.new do
        post_graphql(query_for(single_session_commit), current_user: current_user)
      end

      expect do
        post_graphql(query_for(single_session_commit, squashed_commit), current_user: current_user)
      end.not_to exceed_query_limit(control)

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:project, :repository, :commit0, :agent_sessions, :count)).to eq(1)
      expect(graphql_data_at(:project, :repository, :commit1, :agent_sessions, :count)).to eq(2)
    end

    # `read_duo_workflow` evaluates the `duo_workflow` policy of each distinct
    # project once; that cost is per project, not per session.
    context 'when the sessions belong to another project, as on a fork merge request' do
      let_it_be(:other_project) { create(:project, group: group, developers: user) }
      let_it_be(:other_project_workflows) do
        create_list(:duo_workflows_workflow, 2, project: other_project, user: user)
      end

      let_it_be(:one_session_commit) do
        commit_with_trailers('one-other-project', [other_project_workflows.first.web_url])
      end

      let_it_be(:two_sessions_commit) do
        commit_with_trailers('two-other-project', other_project_workflows.map(&:web_url))
      end

      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
      end

      it 'returns them without querying per session' do
        post_graphql(query_for(one_session_commit), current_user: current_user) # warm up
        control = ActiveRecord::QueryRecorder.new do
          post_graphql(query_for(one_session_commit), current_user: current_user)
        end

        expect do
          post_graphql(query_for(two_sessions_commit), current_user: current_user)
        end.not_to exceed_query_limit(control)

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :repository, :commit0, :agent_sessions)).to eq(
          'count' => 2,
          'nodes' => other_project_workflows.map { |w| session_node(w) }
        )
      end
    end
  end

  context 'when a trailer names a group session' do
    let_it_be(:group_workflow) { create(:duo_workflows_workflow, :agentic_chat, namespace: group, user: user) }
    let(:commit) { commit_with_trailers('group-session', [group_workflow.web_url, workflow.web_url]) }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
    end

    it 'ignores it' do
      expect(agent_sessions).to eq('count' => 1, 'nodes' => [session_node(workflow)])
    end
  end

  context 'when the same SHA is queried in a fork and its upstream' do
    include ProjectForksHelper

    let_it_be(:fork) { fork_project(project, user, repository: true) }

    before_all do
      # The helper gives the fork its own fixture repository, so pull the upstream commits in.
      fork.repository.fetch_source_branch!(project.repository, project.default_branch, fork.default_branch)
      fork.project_setting.update!(duo_features_enabled: true, dap_session_tracking_enabled: true)
    end

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
    end

    it 'resolves each project on its own' do
      stub_feature_flags(dap_session_commit_tracking: project)
      fork_query = query_graphql_field(:commit, { ref: single_session_commit.sha }, agent_sessions_fields)
      post_graphql(<<~GRAPHQL, current_user: current_user)
        {
          upstream: project(fullPath: "#{project.full_path}") { repository { #{fork_query} } }
          fork: project(fullPath: "#{fork.full_path}") { repository { #{fork_query} } }
        }
      GRAPHQL

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:upstream, :repository, :commit, :agent_sessions, :count)).to eq(1)
      expect(graphql_data_at(:fork, :repository, :commit, :agent_sessions, :count)).to eq(0)
    end
  end

  context 'with a granular token' do
    let(:project_assignables) do
      [:read_project, :read_code].map do |permission|
        ::Authz::PermissionGroups::Assignable.for_permission(permission).min_by(&:name).name
      end.uniq
    end

    let(:session_assignable) do
      ::Authz::PermissionGroups::Assignable.for_permission(:read_duo_workflow).min_by(&:name).name
    end

    context 'when the token cannot read sessions' do
      let(:pat) do
        create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project), permissions: project_assignables)
      end

      it 'returns an empty connection, so count matches the redacted nodes' do
        post_graphql(query, token: { personal_access_token: pat })

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :repository, :commit, :agent_sessions)).to eq('count' => 0, 'nodes' => [])
      end
    end

    context 'when the token can read sessions' do
      let(:pat) do
        create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project), permissions: project_assignables,
          additional_scopes: [{ boundary: ::Authz::Boundary.for(:user), permissions: [session_assignable] }])
      end

      it 'returns the session' do
        post_graphql(query, token: { personal_access_token: pat })

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :repository, :commit, :agent_sessions))
          .to eq('count' => 1, 'nodes' => [session_node(workflow)])
      end
    end
  end

  context 'when the commits in a request name more sessions than the limit' do
    let_it_be(:repeat_session_commit) { commit_with_sessions('repeat', workflow) }

    before do
      stub_const('EE::Types::Repositories::CommitType::MAX_AGENT_SESSIONS_PER_REQUEST', 1)
    end

    it 'fails only the commits whose new sessions would pass the limit', :aggregate_failures do
      commits = [single_session_commit, squashed_commit, plain_commit, repeat_session_commit]
      fields = commits.each_with_index.map do |c, index|
        "commit#{index}: #{query_graphql_field(:commit, { ref: c.sha }, agent_sessions_fields)}"
      end
      post_graphql(graphql_query_for(:project, { full_path: project.full_path },
        query_graphql_field(:repository, {}, fields.join("\n"))), current_user: current_user)

      expect(graphql_data_at(:project, :repository, :commit0, :agent_sessions, :count)).to eq(1)
      expect(graphql_data_at(:project, :repository, :commit1, :agent_sessions)).to be_nil
      expect(graphql_data_at(:project, :repository, :commit2, :agent_sessions, :count)).to eq(0)
      expect(graphql_data_at(:project, :repository, :commit3, :agent_sessions, :count)).to eq(1)
      expect(graphql_errors).to contain_exactly(
        a_hash_including('message' => '"agentSessions" can resolve at most 1 sessions in one request.',
          'path' => %w[project repository commit1 agentSessions])
      )
    end
  end
end
