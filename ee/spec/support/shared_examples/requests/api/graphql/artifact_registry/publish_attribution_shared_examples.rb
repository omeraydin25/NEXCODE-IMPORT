# frozen_string_literal: true

using RSpec::Parameterized::TableSyntax

# The including spec defines let_it_be `organization_user` and the methods `post_query(token: {})`,
# `attribution_nodes`, and `stub_attribution_rows(rows)`, which merges each hash into one stubbed
# row. Its query selects `attribution_selection` per row.
RSpec.shared_context 'with Artifact Registry publish attribution rows' do
  let(:sha) { 'deadbeefdeadbeefdeadbeefdeadbeefdeadbeef' }
  let(:attribution_selection) do
    'createdBy { id username } project { id fullPath } commitSha commitPath job { id webPath refName refPath }'
  end

  before do
    stub_attribution_rows(attribution_rows)
  end
end

RSpec.shared_examples 'Artifact Registry publish attribution' do
  include_context 'with Artifact Registry publish attribution rows'

  let_it_be(:publisher) { create(:user) }
  let_it_be(:source_project) { create(:project) }
  let_it_be(:hidden_project) { create(:project, :private) }
  let_it_be(:guest_project) { create(:project, :private) }
  let_it_be(:source_build) { create(:ci_build, project: source_project, ref: 'main') }

  let(:commit_path) { project_commit_path(source_project, sha) }
  let(:attribution) do
    {
      'created_by' => publisher.id.to_s,
      'project_id' => source_project.id.to_s,
      'git_commit_sha' => sha,
      'job_id' => source_build.id.to_s
    }
  end

  let(:attribution_rows) { [attribution] }

  before_all do
    source_project.add_developer(organization_user)
    guest_project.add_guest(organization_user)
  end

  it 'renders the creator, project, raw SHA, a project-derived commit path, and the job', :aggregate_failures do
    post_query

    node = attribution_nodes.first
    expect(graphql_errors).to be_nil
    expect(node['createdBy']['id']).to eq(publisher.to_global_id.to_s)
    expect(node['project']['fullPath']).to eq(source_project.full_path)
    expect(node['commitSha']).to eq(sha)
    expect(node['commitPath']).to eq(commit_path)
    expect(node['job']).to eq(
      'id' => source_build.to_global_id.to_s,
      'webPath' => project_job_path(source_project, source_build),
      'refName' => 'main',
      'refPath' => project_commits_path(source_project, 'main')
    )
  end

  shared_examples 'renders the expected attribution' do
    let(:attribution) { super().merge(reference => value) }

    it 'renders only the values that resolve and that the viewer may see', :aggregate_failures do
      post_query

      node = attribution_nodes.first

      expect(graphql_errors).to be_nil
      expect(node.dig('createdBy', 'id')).to eq(expected_creator&.to_global_id&.to_s)
      expect(node.dig('project', 'fullPath')).to eq(expected_project&.full_path)
      expect(node['commitSha']).to eq(expected_sha)
      expect(node['commitPath']).to eq(expected_path)
    end
  end

  describe 'null, unknown, and hidden creator or project references' do
    let(:unknown_id) { non_existing_record_id.to_s }
    let(:hidden_id) { hidden_project.id.to_s }
    let(:guest_id) { guest_project.id.to_s }

    where(:reference, :value, :expected_creator, :expected_project, :expected_sha, :expected_path) do
      'created_by' | nil              | nil             | ref(:source_project) | ref(:sha) | ref(:commit_path)
      'created_by' | ref(:unknown_id) | nil             | ref(:source_project) | ref(:sha) | ref(:commit_path)
      'created_by' | ''               | nil             | ref(:source_project) | ref(:sha) | ref(:commit_path)
      'created_by' | 'abc'            | nil             | ref(:source_project) | ref(:sha) | ref(:commit_path)
      'project_id' | nil              | ref(:publisher) | nil                  | nil       | nil
      'project_id' | ref(:unknown_id) | ref(:publisher) | nil                  | nil       | nil
      'project_id' | ref(:hidden_id)  | ref(:publisher) | nil                  | nil       | nil
      'project_id' | ref(:guest_id)   | ref(:publisher) | ref(:guest_project)  | nil       | nil
    end

    with_them do
      it_behaves_like 'renders the expected attribution'
    end
  end

  describe 'malformed and boundary SHAs' do
    let(:reference) { 'git_commit_sha' }
    let(:expected_creator) { publisher }
    let(:expected_project) { source_project }
    let(:short_sha) { 'a' * 7 }
    let(:long_sha) { 'a' * 64 }

    where(:value, :expected_sha, :expected_path) do
      ''              | nil             | nil
      'nothex!'       | nil             | nil
      ('a' * 6)       | nil             | nil
      ('g' * 40)      | nil             | nil
      ('a' * 65)      | nil             | nil
      1234567         | nil             | nil
      ref(:short_sha) | ref(:short_sha) | lazy { project_commit_path(source_project, short_sha) }
      ref(:long_sha)  | ref(:long_sha)  | lazy { project_commit_path(source_project, long_sha) }
    end

    with_them do
      it_behaves_like 'renders the expected attribution'
    end
  end

  describe 'job references that do not resolve for the viewer' do
    let_it_be(:other_build) { create(:ci_build, project: create(:project)) }
    let_it_be(:hidden_build) { create(:ci_build, project: hidden_project) }
    let_it_be(:builds_off_project) { create(:project, :private, :builds_disabled) }
    let_it_be(:builds_off_build) { create(:ci_build, project: builds_off_project) }
    let_it_be(:bridge) { create(:ci_bridge, project: source_project) }

    before_all do
      other_build.project.add_developer(organization_user)
      builds_off_project.add_developer(organization_user)
    end

    where(:case_name, :project_id, :job_id) do
      'no stored job'                | lazy { source_project.id.to_s }     | nil
      'an unknown job'               | lazy { source_project.id.to_s }     | lazy { non_existing_record_id.to_s }
      'no project'                   | nil                                 | lazy { source_build.id.to_s }
      'a hidden project'             | lazy { hidden_project.id.to_s }     | lazy { hidden_build.id.to_s }
      'a job of another project'     | lazy { source_project.id.to_s }     | lazy { other_build.id.to_s }
      'no read_build on the project' | lazy { builds_off_project.id.to_s } | lazy { builds_off_build.id.to_s }
      'a bridge'                     | lazy { source_project.id.to_s }     | lazy { bridge.id.to_s }
    end

    with_them do
      let(:attribution) { super().merge('project_id' => project_id, 'job_id' => job_id) }

      it 'renders a null job without an error', :aggregate_failures do
        post_query

        expect(graphql_errors).to be_nil
        expect(attribution_nodes.first['job']).to be_nil
      end
    end
  end

  # Session-authenticated requests skip granular token checks, so these prove each attribution field
  # still applies the check of the type it returns or resolves through.
  describe 'with a granular personal access token' do
    let(:project_permissions) { %w[read_project read_job] }
    let(:user_permissions) { %w[read_user] }
    let(:pat) do
      scopes = [{ boundary: ::Authz::Boundary.for(:instance), permissions: %w[read_organization] }]
      scopes << { boundary: ::Authz::Boundary.for(source_project), permissions: project_permissions }
      scopes << { boundary: ::Authz::Boundary.for(:user), permissions: user_permissions } if user_permissions.any?

      create(:granular_pat, user: organization_user, additional_scopes: scopes)
    end

    def node_for_token
      post_query(token: { personal_access_token: pat })

      expect(graphql_errors).to be_nil
      attribution_nodes.first
    end

    it 'renders every attribution value when the token holds each permission', :aggregate_failures do
      node = node_for_token

      expect(node.dig('createdBy', 'id')).to eq(publisher.to_global_id.to_s)
      expect(node.dig('project', 'fullPath')).to eq(source_project.full_path)
      expect(node['commitSha']).to eq(sha)
      expect(node['commitPath']).to eq(commit_path)
      expect(node.dig('job', 'id')).to eq(source_build.to_global_id.to_s)
    end

    context 'when the token lacks read_project on the source project' do
      let(:project_permissions) { %w[read_job] }
      let(:attribution_selection) { 'commitSha commitPath' }

      it 'renders null commit fields even when the query does not select the project', :aggregate_failures do
        node = node_for_token

        expect(node['commitSha']).to be_nil
        expect(node['commitPath']).to be_nil
      end
    end

    context 'when the token lacks read_project and the query selects only the job' do
      let(:project_permissions) { %w[read_job] }
      let(:attribution_selection) { 'job { id }' }

      it 'renders a null job' do
        expect(node_for_token['job']).to be_nil
      end
    end

    context 'when the token lacks read_user' do
      let(:user_permissions) { [] }

      it 'renders a null publisher and the other values', :aggregate_failures do
        node = node_for_token

        expect(node['createdBy']).to be_nil
        expect(node['commitSha']).to eq(sha)
        expect(node.dig('job', 'id')).to eq(source_build.to_global_id.to_s)
      end
    end

    context 'when the token lacks read_job on the source project' do
      let(:project_permissions) { %w[read_project] }

      it 'renders a null job and the other values', :aggregate_failures do
        node = node_for_token

        expect(node['job']).to be_nil
        expect(node.dig('project', 'fullPath')).to eq(source_project.full_path)
        expect(node['commitSha']).to eq(sha)
      end
    end
  end

  it 'reads Artifact Registry without touching Gitaly, since the join reads no repository' do
    expect { post_query }.not_to change { Gitlab::GitalyClient.get_request_count }
  end
end

# For the surfaces that return a page of rows. Each project is private and in its own group, so
# every row needs its own access check.
RSpec.shared_examples 'Artifact Registry publish attribution page' do
  include_context 'with Artifact Registry publish attribution rows'

  let_it_be(:page_creators) { create_list(:user, 5) }
  let_it_be(:page_groups) { create_list(:group, 5, :private) }
  let_it_be(:page_projects) { page_groups.map { |group| create(:project, :private, group: group) } }
  let_it_be(:page_builds) { page_projects.map { |project| create(:ci_build, project: project) } }

  let(:attribution_rows) { rows_for(1) }

  before_all do
    page_projects.each { |project| project.add_developer(organization_user) }
  end

  def rows_for(count)
    page_creators.first(count).zip(page_projects, page_builds).map do |creator, project, build|
      {
        'created_by' => creator.id.to_s,
        'project_id' => project.id.to_s,
        'git_commit_sha' => sha,
        'job_id' => build.id.to_s
      }
    end
  end

  it 'issues no more queries for a five-row page than for a one-row page', :aggregate_failures,
    :use_sql_query_cache do
    post_query # fills the caches the first request of an example fills
    control = ActiveRecord::QueryRecorder.new(skip_cached: false) { post_query }

    stub_attribution_rows(rows_for(5))

    expect { post_query }.to issue_same_number_of_queries_as(control)
    expect(graphql_errors).to be_nil
    expect(attribution_nodes.map { |node| node.dig('createdBy', 'id') })
      .to eq(page_creators.map { |creator| creator.to_global_id.to_s })
    expect(attribution_nodes.map { |node| node.dig('project', 'fullPath') }).to eq(page_projects.map(&:full_path))
    expect(attribution_nodes.pluck('commitSha')).to all(eq(sha))
    expect(attribution_nodes.map { |node| node.dig('job', 'id') }).to eq(page_builds.map { |b| b.to_global_id.to_s })
  end
end
