# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Reading pipeline creation data with a fine-grained personal access token',
  :clean_gitlab_redis_shared_state, feature_category: :pipeline_composition do
  include GraphqlHelpers
  include ReactiveCachingHelpers

  let_it_be(:content) { File.read(Rails.root.join('spec/support/gitlab_stubs/gitlab_ci.yml')) }
  let_it_be(:project) { create(:project, :custom_repo, :private, files: { '.gitlab-ci.yml' => content }) }
  let_it_be(:user) { create(:user, maintainer_of: project) }

  let(:boundary_object) { project }
  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

  def project_query(fields)
    graphql_query_for(:project, { full_path: project.full_path }, "id #{fields}")
  end

  describe 'Project.ciConfigVariables' do
    let(:service) { Ci::ListConfigVariablesService.new(project, user) }
    let(:query) do
      project_query(query_graphql_field(:ci_config_variables,
        { ref: project.default_branch, fail_on_cache_miss: false }, 'key'))
    end

    before do
      allow(Ci::ListConfigVariablesService).to receive(:new).and_return(service)
      synchronous_reactive_cache(service)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :create_pipeline] do
      let(:skipped_data_path) { %i[project ci_config_variables] + [0, :key] }
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project id] }
      let(:field_data_path) { %i[project ci_config_variables] }
    end
  end

  describe 'Project.ciPipelineCreationRequest' do
    let(:creation_request) { ::Ci::PipelineCreation::Requests.start_for_project(project) }
    let(:query) do
      project_query(query_graphql_field(:ci_pipeline_creation_request,
        { request_id: creation_request['id'] }, 'status'))
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :create_pipeline, :read_pipeline] do
      let(:skipped_data_path) { %i[project ci_pipeline_creation_request status] }
    end

    [
      [:read_project, :create_pipeline],
      [:read_project, :read_merge_request, :read_pipeline]
    ].each do |permissions|
      it_behaves_like 'denying a granular token that only authorizes the parent of a field', permissions do
        let(:parent_data_path) { %i[project id] }
        let(:field_data_path) { %i[project ci_pipeline_creation_request] }
      end
    end
  end

  describe 'MergeRequest.pipelineCreationRequests' do
    let_it_be(:merge_request) { create(:merge_request, source_project: project, target_project: project) }

    let(:query) do
      project_query(query_graphql_field(:merge_request, { iid: merge_request.iid.to_s },
        'pipelineCreationRequests { status }'))
    end

    before do
      ::Ci::PipelineCreation::Requests.start_for_merge_request(merge_request)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_merge_request, :read_pipeline] do
      let(:skipped_data_path) { %i[project merge_request pipeline_creation_requests] + [0, :status] }
    end

    it 'returns an empty list to a granular token that cannot read pipelines', :aggregate_failures do
      pat = create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project),
        permissions: [:read_project, :read_merge_request])

      post_graphql(query, token: { personal_access_token: pat })

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:project, :merge_request)).to be_present
      expect(graphql_data_at(:project, :merge_request, :pipeline_creation_requests)).to eq([])
    end
  end
end
