# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Duo::RiskAssessment::Placeholder, feature_category: :dap_code_review do
  describe '.for' do
    let(:diff_head_sha) { 'a' * 40 }
    let(:merge_request_diff) { build_stubbed(:merge_request_diff, head_commit_sha: diff_head_sha) }
    let(:merge_request) { build_stubbed(:merge_request, latest_merge_request_diff: merge_request_diff) }

    subject(:result) { described_class.for(merge_request) }

    it 'builds a completed assessment for the head commit of the merge request' do
      expect(result).to have_attributes(
        id: ::Gitlab::GlobalId.build(model_name: 'MergeRequests::RiskAssessment', id: merge_request.id),
        status: 'completed',
        risk_level: 'high',
        head_sha: diff_head_sha
      )
      expect(result.criteria_files).to contain_exactly(have_attributes(layer: 'project', commit_sha: diff_head_sha))
    end

    context 'when the merge request has no diff head commit' do
      let(:diff_head_sha) { nil }

      it 'uses a blank commit SHA' do
        expect(result.head_sha).to eq(::Gitlab::Git::SHA1_BLANK_SHA)
        expect(result.criteria_files.first.commit_sha).to eq(::Gitlab::Git::SHA1_BLANK_SHA)
      end
    end

    context 'when the merge request has no diff yet' do
      let(:merge_request_diff) { nil }

      it 'uses a blank commit SHA without reading the source branch' do
        expect(merge_request).not_to receive(:source_branch_head)

        expect(result.head_sha).to eq(::Gitlab::Git::SHA1_BLANK_SHA)
      end
    end
  end
end
