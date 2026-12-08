# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Duo::CodeReview::AutomatedRules, feature_category: :dap_code_review do
  using RSpec::Parameterized::TableSyntax

  let(:target_branch) { 'master' }
  let(:source_branch) { 'feature' }
  let(:author) { instance_double(User, username: 'alice') }
  let(:merge_request) do
    instance_double(MergeRequest, target_branch: target_branch, source_branch: source_branch, author: author)
  end

  describe '#apply_to?' do
    subject(:applies) { described_class.new(layer: nil, patterns: patterns).apply_to?(merge_request) }

    context 'without patterns' do
      let(:patterns) { {} }

      it { is_expected.to be(false) }
    end

    context 'when matching a pattern against the merge request' do
      where(:category, :pattern, :value, :expected) do
        'target_branches' | 'master'     | 'master'              | true
        'target_branches' | 'master'     | 'develop'             | false
        'source_branches' | 'feature'    | 'feature'             | true
        'source_branches' | 'renovate/*' | 'renovate/lodash-4.x' | true
        'source_branches' | 'renovate/*' | 'renovate/npm/lodash' | true
        'source_branches' | 'renovate/*' | 'feature/foo'         | false
        'authors'         | 'alice'      | 'alice'               | true
        'authors'         | 'alice'      | 'bob'                 | false
      end

      with_them do
        let(:patterns) { { category => [pattern] } }
        let(:target_branch) { category == 'target_branches' ? value : 'unmatched' }
        let(:source_branch) { category == 'source_branches' ? value : 'unmatched' }
        let(:author) { instance_double(User, username: category == 'authors' ? value : 'unmatched') }

        it { is_expected.to be(expected) }
      end
    end

    context 'when the merge request has no author' do
      let(:patterns) { { 'authors' => ['*'] } }
      let(:author) { nil }

      it { is_expected.to be(false) }
    end

    context 'when a pattern contains a null byte' do
      let(:patterns) { { 'authors' => ["\0", 'alice'] } }

      it { is_expected.to be(true) }
    end
  end
end
