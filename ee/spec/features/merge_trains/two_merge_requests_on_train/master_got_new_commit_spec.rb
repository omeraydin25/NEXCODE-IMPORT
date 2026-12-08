# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Two merge requests on a merge train', feature_category: :merge_trains do
  include RepoHelpers

  include_context 'with two merge requests on a merge train'

  let(:key) { create(:key, user: project.first_owner) }

  context 'when master got a new commit', :sidekiq_inline do
    before do
      push_commit_to_master

      merge_request_1.reload
      merge_request_2.reload
    end

    it 're-creates a pipeline for merge request 1' do
      expect(merge_request_1.all_pipelines.count).to eq(2)
      expect(merge_request_1.merge_train_car.pipeline.target_sha)
        .to eq(merge_request_1.target_branch_sha)
    end

    it 're-creates a pipeline for merge request 2' do
      expect(merge_request_2.all_pipelines.count).to eq(2)
      expect(merge_request_2.merge_train_car.pipeline.target_sha)
        .to eq(project.repository.commit(merge_request_1.train_ref_path).sha)
    end

    it 'does not recreate pipeline when merge request 1 refreshed again' do
      expect { AutoMergeProcessWorker.perform_async(merge_request_1.id) }
        .not_to change { merge_request_1.all_pipelines.count }
    end

    context 'when the pipeline for merge request 1 succeeded' do
      before do
        merge_request_1.merge_train_car.pipeline.succeed!

        merge_request_1.reload
      end

      it 'does not have a temporarily unapproved flag' do
        expect(merge_request_1.approval_state.temporarily_unapproved?).to be_falsey
      end

      it 'merges merge request 1' do
        expect(merge_request_1).to be_merged
        expect(merge_request_1.metrics.merged_by).to eq(maintainer_1)
      end

      context 'when the pipeline for merge request 2 succeeded' do
        before do
          merge_request_2.merge_train_car.pipeline.succeed!

          merge_request_2.reload
        end

        it 'does not have a temporarily unapproved flag' do
          expect(merge_request_2.approval_state.temporarily_unapproved?).to be_falsey
        end

        it 'merges merge request 2' do
          expect(merge_request_2).to be_merged
          expect(merge_request_2.metrics.merged_by).to eq(maintainer_2)
        end
      end
    end

    def push_commit_to_master
      branch = project.default_branch_or_main
      simulate_post_receive(project, branch, key.shell_id) do
        create_file_in_repo(project, branch, branch, 'test.txt', 'This is a test')
      end
    end
  end
end
