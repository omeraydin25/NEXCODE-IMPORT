# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::MergeRequests::AcceptMergeRequestTool, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) do
    create(:project, :repository, maintainers: [user], merge_pipelines_enabled: true, merge_trains_enabled: true)
  end

  let(:merge_request) { create(:merge_request, source_project: project) }
  let(:strategy) { 'add_to_merge_train_when_checks_pass' }
  let(:arguments) do
    { project_id: project.id.to_s, merge_request_iid: merge_request.iid, sha: merge_request.diff_head_sha,
      strategy: strategy }
  end

  let(:tool) { described_class.new(current_user: user, params: arguments, version: '0.1.0', access_token: nil) }
  let(:graphql_result) do
    { 'data' => { 'mergeRequestAccept' => { 'errors' => [Mutations::MergeRequests::Accept::MERGE_FAILED] } } }
  end

  before do
    stub_licensed_features(merge_pipelines: true, merge_trains: true)
    allow(GitlabSchema).to receive(:execute).and_return(graphql_result)
  end

  describe '#execute' do
    subject(:message) { tool.execute[:content].first[:text] }

    context 'when the head pipeline passed' do
      before do
        create(:ci_pipeline, :success, project: project, ref: merge_request.source_branch,
          sha: merge_request.diff_head_sha, merge_requests_as_head_pipeline: [merge_request])
      end

      it 'suggests retrying with merge_train' do
        expect(message).to end_with("Retry with strategy 'merge_train' to add the merge request to the merge train.")
      end

      context 'when merge_train itself fails' do
        let(:strategy) { 'merge_train' }

        it 'suggests checking the merge and pipeline status' do
          expect(message).to include('Use get_merge_request with include: ["pipelines"]')
        end
      end
    end

    context 'when there is no head pipeline' do
      it 'explains how to check and resolve a missing head pipeline' do
        expect(message).to end_with(
          'Use get_merge_request with include: ["pipelines"] to check the merge status and the pipeline ' \
            'for the current head. Run a head pipeline if one is missing, or wait for it to finish if it is running.'
        )
      end
    end

    context 'when merge trains are turned off in the project settings' do
      let_it_be(:project) do
        create(:project, :repository, maintainers: [user], merge_pipelines_enabled: true, merge_trains_enabled: false)
      end

      it 'keeps the omit-strategy hint' do
        expect(message).to end_with('Omit strategy to merge immediately.')
      end
    end

    context 'when merge trains are unavailable on the project' do
      before do
        stub_licensed_features(merge_trains: false)
      end

      it 'keeps the omit-strategy hint' do
        expect(message).to end_with('Omit strategy to merge immediately.')
      end
    end
  end
end
