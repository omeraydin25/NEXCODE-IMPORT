# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Entities::CommitWithStats, feature_category: :source_code_management do
  describe '#as_json' do
    subject(:stats) { described_class.new(commit).as_json[:stats] }

    let_it_be(:project) { create(:project, :repository) }

    let(:commit) { project.commit }

    context 'when the commit came with short stats from Gitaly' do
      before do
        allow(commit).to receive(:short_stats)
          .and_return(Gitaly::CommitStatInfo.new(additions: 3, deletions: 2, changed_files: 1))
      end

      it 'uses them without requesting the CommitStats RPC' do
        expect(Gitlab::Git::CommitStats).not_to receive(:new)

        expect(stats).to eq(additions: 3, deletions: 2, total: 5)
      end
    end

    context 'when the commit has no short stats' do
      it 'falls back to the CommitStats RPC' do
        expect(commit.short_stats).to be_nil

        expect(stats).to eq(
          additions: commit.stats.additions,
          deletions: commit.stats.deletions,
          total: commit.stats.total
        )
      end
    end
  end
end
