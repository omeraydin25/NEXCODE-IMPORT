# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ComparisonPipelineCandidates, feature_category: :security_policy_management do
  let_it_be(:project) { create(:project) }
  let_it_be(:sha) { 'a' * 40 }

  let(:max_candidates) { MergeRequest::MAX_CHECKED_PIPELINES_FOR_SECURITY_REPORT_COMPARISON }

  subject(:candidates) { described_class.new(project).filter(pipelines) }

  def create_pipeline(status, sha: self.sha)
    create(:ee_ci_pipeline, status, project: project, ref: 'main', sha: sha)
  end

  def create_descendant_chain(parent, statuses)
    statuses.reduce(parent) { |upstream, status| create(:ee_ci_pipeline, status, child_of: upstream) }
  end

  describe '#filter' do
    let(:completed) { create_pipeline(:success) }
    let(:manual) { create_pipeline(:blocked) }
    let(:running) { create_pipeline(:running) }
    let(:pipelines) { [running, manual, completed] }

    it 'keeps the completed and manual pipelines and drops the ones that have not completed' do
      expect(candidates).to eq([manual, completed])
    end

    where(:descendant_statuses, :kept) do
      [
        [[:success], true],
        [[:running, :success], true],
        [[:running, :running, :blocked], true],
        [[:running, :running, :running, :success], false],
        [[:running], false]
      ]
    end

    with_them do
      before do
        create_descendant_chain(running, descendant_statuses)
      end

      it 'keeps a pipeline that has not completed only through a completed or manual descendant up to 3 levels deep' do
        expect(candidates.include?(running)).to eq(kept)
      end
    end

    context 'when the completed descendant is a multi-project downstream pipeline' do
      before do
        downstream = create(:ee_ci_pipeline, :success)
        create(:ci_sources_pipeline, source_job: create(:ci_bridge, pipeline: running), pipeline: downstream)
      end

      it 'drops the pipeline' do
        expect(candidates).not_to include(running)
      end
    end

    context 'when the completed descendants are in different partitions' do
      let(:other_running) { create_pipeline(:running) }
      let(:pipelines) { [running, other_running] }

      before do
        create(:ee_ci_pipeline, :success, child_of: running)
        create(:ee_ci_pipeline, :success, child_of: other_running, partition_id: ci_testing_partition_id)
      end

      it 'keeps both pipelines' do
        expect(candidates).to contain_exactly(running, other_running)
      end
    end

    context 'when a descendant level has more rows than the pluck limit' do
      let(:other_running) { create_pipeline(:running) }
      let(:pipelines) { [running, other_running] }

      before do
        stub_const('ApplicationRecord::MAX_PLUCK', 1)
        create(:ee_ci_pipeline, :success, child_of: running)
        create(:ee_ci_pipeline, :success, child_of: other_running)
      end

      it 'splits the lookup and keeps every pipeline with a completed descendant' do
        expect(candidates).to contain_exactly(running, other_running)
      end
    end

    context 'when rows of another project fill the pluck limit' do
      let(:other_running) { create_pipeline(:running) }
      let(:pipelines) { [running, other_running] }

      before do
        stub_const('ApplicationRecord::MAX_PLUCK', 1)
        create(:ci_sources_pipeline, source_job: create(:ci_bridge, pipeline: running),
          pipeline: create(:ee_ci_pipeline, :success))
        create(:ee_ci_pipeline, :success, child_of: other_running)
      end

      it 'still splits the lookup' do
        expect(candidates).to contain_exactly(other_running)
      end
    end

    context 'when a pipeline that has not completed is older than the limit of completed pipelines for its SHA' do
      let(:stuck) { create_pipeline(:running) }
      let(:pipelines) { [*Array.new(max_candidates) { create_pipeline(:success) }, stuck] }

      before do
        create(:ee_ci_pipeline, :success, child_of: stuck)
        pipelines
      end

      it 'does not check its descendants' do
        expect(ActiveRecord::QueryRecorder.new { candidates }.count).to eq(0)
        expect(candidates).to eq(pipelines.first(max_candidates))
      end
    end

    context 'with more candidates than the limit per SHA' do
      let(:other_sha) { 'b' * 40 }
      let(:pipelines) do
        [*Array.new(max_candidates + 1) { create_pipeline(:running) }, create_pipeline(:running, sha: other_sha)]
      end

      before do
        pipelines.each { |pipeline| create(:ee_ci_pipeline, :success, child_of: pipeline) }
      end

      it 'keeps the first pipelines of each SHA up to the limit' do
        expect(candidates).to eq(pipelines.first(max_candidates) + [pipelines.last])
      end
    end

    context 'with several pipelines that have completed descendants' do
      def create_running_with_completed_grandchild
        create_pipeline(:running).tap { |pipeline| create_descendant_chain(pipeline, [:running, :success]) }
      end

      it 'checks their descendants without N+1 queries' do
        single = [create_running_with_completed_grandchild]
        control = ActiveRecord::QueryRecorder.new { described_class.new(project).filter(single) }

        running_pipelines = Array.new(3) { create_running_with_completed_grandchild }

        expect { described_class.new(project).filter(running_pipelines) }.not_to exceed_query_limit(control)
        expect(described_class.new(project).filter(running_pipelines)).to match_array(running_pipelines)
      end
    end
  end
end
