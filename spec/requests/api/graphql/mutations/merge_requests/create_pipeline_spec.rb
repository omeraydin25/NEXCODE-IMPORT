# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'MergeRequestPipelineCreate', :clean_gitlab_redis_shared_state, :sidekiq_inline,
  feature_category: :pipeline_composition do
  include GraphqlHelpers

  let_it_be(:project) { create(:project, :public, :repository) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:merge_request) do
    create(:merge_request, source_project: project, source_branch: 'feature', target_branch: 'master')
  end

  let(:params) { {} }

  let(:mutation) do
    graphql_mutation(
      :merge_request_pipeline_create,
      { project_path: project.full_path, iid: merge_request.iid.to_s, **params },
      'errors'
    )
  end

  let(:mutation_response) { graphql_mutation_response(:merge_request_pipeline_create) }

  before do
    stub_ci_pipeline_yaml_file(<<~YAML)
      spec:
        inputs:
          job_name:
            default: test
      ---
      "$[[ inputs.job_name ]]":
        script: echo test
        rules:
          - if: $CI_PIPELINE_SOURCE == "merge_request_event"
    YAML
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', :create_merge_request_pipeline do
    let(:boundary_object) { project }
    let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
  end

  it 'creates a merge request pipeline in a worker and tracks it', :aggregate_failures do
    expect { post_graphql_mutation(mutation, current_user: user) }.to change { ::Ci::Pipeline.count }.by(1)

    pipeline = ::Ci::Pipeline.last
    expect(mutation_response['errors']).to be_empty
    expect(pipeline).to have_attributes(merge_request: merge_request, source: 'merge_request_event',
      ref: merge_request.ref_path)
    expect(::Ci::PipelineCreation::Requests.for_merge_request(merge_request))
      .to contain_exactly(a_hash_including('status' => 'succeeded', 'pipeline_id' => pipeline.id))
  end

  context 'when passing variables and inputs' do
    let(:params) do
      {
        variables: [{ key: 'DEPLOY_ENV', value: 'staging', variable_type: 'ENV_VAR' }],
        inputs: [{ name: 'job_name', value: 'my-input-job' }]
      }
    end

    it 'creates the pipeline with them applied', :aggregate_failures do
      post_graphql_mutation(mutation, current_user: user)

      pipeline = ::Ci::Pipeline.last
      expect(pipeline.variables.map(&:key)).to contain_exactly('DEPLOY_ENV')
      expect(pipeline.builds.map(&:name)).to contain_exactly('my-input-job')
    end
  end

  context 'when an input is not defined in the config' do
    let(:params) { { inputs: [{ name: 'unknown_input', value: 'value' }] } }

    it 'records the request as failed', :aggregate_failures do
      post_graphql_mutation(mutation, current_user: user)

      expect(mutation_response['errors']).to be_empty
      expect(::Ci::PipelineCreation::Requests.for_merge_request(merge_request))
        .to contain_exactly(a_hash_including('status' => 'failed'))
    end
  end

  context 'when the user cannot create pipelines' do
    it 'returns an error without starting a request or a worker', :aggregate_failures do
      expect(::MergeRequests::CreatePipelineWorker).not_to receive(:perform_async)

      post_graphql_mutation(mutation, current_user: create(:user))

      expect(mutation_response['errors']).to contain_exactly('Insufficient permissions to create a new pipeline')
      expect(::Ci::PipelineCreation::Requests.for_merge_request(merge_request)).to be_empty
    end
  end

  context 'when the merge request has no commits' do
    before do
      allow_next_found_instance_of(MergeRequest) do |mr|
        allow(mr).to receive(:has_no_commits?).and_return(true)
      end
    end

    it 'returns an error without starting a worker', :aggregate_failures do
      expect(::MergeRequests::CreatePipelineWorker).not_to receive(:perform_async)

      post_graphql_mutation(mutation, current_user: user)

      expect(mutation_response['errors'])
        .to contain_exactly('Cannot create a pipeline for this merge request: no commits to build.')
    end
  end

  context 'when the user cannot read the merge request' do
    let_it_be(:private_project) { create(:project, :private, :repository) }
    let_it_be(:private_merge_request) { create(:merge_request, source_project: private_project) }

    let(:mutation) do
      graphql_mutation(
        :merge_request_pipeline_create,
        { project_path: private_merge_request.project.full_path, iid: private_merge_request.iid.to_s },
        'errors'
      )
    end

    it 'returns a resource not available error' do
      post_graphql_mutation(mutation, current_user: create(:user))

      expect_graphql_errors_to_include(Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR)
    end
  end

  context 'when the merge request does not exist' do
    let(:mutation) do
      graphql_mutation(:merge_request_pipeline_create, { project_path: project.full_path, iid: '0' }, 'errors')
    end

    it 'returns a resource not available error' do
      post_graphql_mutation(mutation, current_user: user)

      expect_graphql_errors_to_include(Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR)
    end
  end
end
