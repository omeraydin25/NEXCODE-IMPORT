# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::MergeRequests::AcceptMergeRequestService, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) do
    create(:project, :repository, :public, maintainers: [user],
      merge_pipelines_enabled: true, merge_trains_enabled: true)
  end

  let(:merge_request) { create(:merge_request, source_project: project) }
  let(:service) { described_class.new(name: 'accept_merge_request') }
  let(:request) { Grape::Request.new(Rack::MockRequest.env_for('/api/v4/mcp')) }
  let(:params) do
    {
      arguments: {
        project_id: project.id.to_s,
        merge_request_iid: merge_request.iid,
        sha: merge_request.diff_head_sha,
        strategy: strategy
      }
    }
  end

  before do
    stub_licensed_features(merge_pipelines: true, merge_trains: true)
    service.set_cred(current_user: user)
  end

  describe '#execute' do
    subject(:message) { service.execute(request: request, params: params)[:content].first[:text] }

    context 'when a strategy fails on a project with merge trains enabled' do
      let(:strategy) { 'add_to_merge_train_when_checks_pass' }

      context 'when the head pipeline passed' do
        before do
          create(:ci_pipeline, :success, project: project, ref: merge_request.source_branch,
            sha: merge_request.diff_head_sha, merge_requests_as_head_pipeline: [merge_request])
        end

        it 'suggests the merge_train strategy instead of omitting the strategy', :aggregate_failures do
          expect(message).to include('The merge failed')
          expect(message).to include("Retry with strategy 'merge_train'")
          expect(message).not_to include('Omit strategy')
        end
      end

      context 'when there is no head pipeline' do
        it 'explains how to check and resolve a missing head pipeline', :aggregate_failures do
          expect(message).to include('The merge failed')
          expect(message).to end_with(
            'Use get_merge_request with include: ["pipelines"] to check the merge status and the pipeline ' \
              'for the current head. Run a head pipeline if one is missing, or wait for it to finish if it is running.'
          )
          expect(message).not_to include("Retry with strategy 'merge_train'")
          expect(message).not_to include('Omit strategy')
        end
      end
    end

    context 'when the merge_train strategy fails on a project with merge trains enabled' do
      let(:strategy) { 'merge_train' }

      it 'suggests checking the merge and pipeline status', :aggregate_failures do
        expect(message).to include('The merge failed')
        expect(message).to include('Use get_merge_request with include: ["pipelines"]')
        expect(message).not_to include('Omit strategy')
        expect(message).not_to include("Retry with strategy 'merge_train'")
      end
    end

    context 'when a strategy fails on a project without a merge train license' do
      let(:strategy) { 'merge_when_checks_pass' }

      before do
        stub_licensed_features(merge_trains: false)
      end

      it 'keeps the omit-strategy hint', :aggregate_failures do
        expect(message).to include('The merge failed')
        expect(message).to include('Omit strategy to merge immediately.')
        expect(message).not_to include("Retry with strategy 'merge_train'")
      end
    end
  end
end
