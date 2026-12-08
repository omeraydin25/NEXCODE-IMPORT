# frozen_string_literal: true

RSpec.shared_context 'with two merge requests on a merge train' do
  let(:project) { create(:project, :repository) }
  let_it_be(:maintainer_1) { create(:user) }
  let_it_be(:maintainer_2) { create(:user) }

  let(:merge_request_1) do
    create(:merge_request,
      source_branch: 'feature', source_project: project,
      target_branch: 'master', target_project: project,
      merge_status: 'can_be_merged')
  end

  let(:merge_request_2) do
    create(:merge_request,
      source_branch: 'signed-commits', source_project: project,
      target_branch: 'master', target_project: project,
      merge_status: 'can_be_merged')
  end

  let(:ci_yaml) do
    { test: { stage: 'test', script: 'echo', only: ['merge_requests'] } }
  end

  before do
    project.add_maintainer(maintainer_1)
    project.add_maintainer(maintainer_2)
    stub_licensed_features(merge_pipelines: true, merge_trains: true)
    project.update!(merge_pipelines_enabled: true, merge_trains_enabled: true)
    stub_ci_pipeline_yaml_file(YAML.dump(ci_yaml))

    head_pipeline = instance_double(Ci::Pipeline, complete?: true, active?: false, created?: false,
      merge_train_pipeline?: false, completed_merge_train_pipeline?: false)
    allow(merge_request_1).to receive(:diff_head_pipeline) { head_pipeline }
    allow(merge_request_2).to receive(:diff_head_pipeline) { head_pipeline }

    AutoMergeService.new(project, maintainer_1, { sha: merge_request_1.diff_head_sha })
      .execute(merge_request_1, AutoMergeService::STRATEGY_MERGE_TRAIN)
    AutoMergeService.new(project, maintainer_2, { sha: merge_request_2.diff_head_sha })
      .execute(merge_request_2, AutoMergeService::STRATEGY_MERGE_TRAIN)

    merge_request_1.reload
    merge_request_2.reload
  end
end
