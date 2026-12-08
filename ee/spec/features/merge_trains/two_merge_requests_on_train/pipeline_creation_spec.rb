# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Two merge requests on a merge train', feature_category: :merge_trains do
  include_context 'with two merge requests on a merge train'

  it 'creates a pipeline for merge request 1', :sidekiq_might_not_need_inline do
    expect(merge_request_1.merge_train_car.pipeline).to be_merged_result_pipeline
    expect(merge_request_1.merge_train_car.pipeline.user).to eq(maintainer_1)
    expect(merge_request_1.merge_train_car.pipeline.ref).to eq(merge_request_1.train_ref_path)
    expect(merge_request_1.merge_train_car.pipeline.target_sha)
      .to eq(project.repository.commit('refs/heads/master').sha)
  end

  it 'creates a pipeline for merge request 2', :sidekiq_might_not_need_inline do
    expect(merge_request_2.merge_train_car.pipeline).to be_merged_result_pipeline
    expect(merge_request_2.merge_train_car.pipeline.user).to eq(maintainer_2)
    expect(merge_request_2.merge_train_car.pipeline.ref).to eq(merge_request_2.train_ref_path)
    expect(merge_request_2.merge_train_car.pipeline.target_sha)
      .to eq(project.repository.commit(merge_request_1.train_ref_path).sha)
  end

  it 'does not merge anything yet' do
    expect(merge_request_1).to be_opened
    expect(merge_request_2).to be_opened
  end
end
