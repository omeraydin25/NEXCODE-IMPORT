# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Geo::BulkRegistryMark::Planner, feature_category: :geo_replication do
  let(:data_types) { %w[job_artifact pipeline_artifact] }
  let(:shard_index) { 0 }
  let(:shard_count) { 1 }
  let(:planner) { described_class.new(data_types: data_types, shard_index: shard_index, shard_count: shard_count) }

  let_it_be(:project) { create(:project) }
  let(:project_hash) { Digest::SHA2.hexdigest(project.id.to_s) }
  let(:project_prefix) { "#{project_hash[0, 2]}/#{project_hash[2, 2]}/#{project_hash}/" }
  let(:job_artifact) { create(:ci_job_artifact, :archive, job: create(:ci_build, project: project)) }
  let(:pipeline_artifact) { create(:ci_pipeline_artifact, pipeline: create(:ci_pipeline, project: project)) }

  before do
    stub_artifacts_object_storage
    allow(Ci::PipelineArtifactUploader).to receive(:object_store_options)
      .and_return(JobArtifactUploader.object_store_options)
  end

  def units
    planner.each_unit.to_a
  end

  describe '.merge_request_id_ranges' do
    using RSpec::Parameterized::TableSyntax

    where(:prefix, :max_id, :ranges) do
      123 | 500        | [123..123]
      123 | 1_239_999  | [123..123, 1230..1239, 12300..12399, 123_000..123_999, 1_230_000..1_239_999]
      123 | 1_235_000  | [123..123, 1230..1239, 12300..12399, 123_000..123_999, 1_230_000..1_235_000]
      999 | 1_235_000  | [999..999, 9990..9999, 99900..99999, 999_000..999_999]
    end

    with_them do
      it 'returns the merge request id ranges listed under the prefix' do
        expect(described_class.merge_request_id_ranges(prefix, max_id)).to eq(ranges)
      end
    end
  end

  describe '.plan_day_ranges' do
    before do
      stub_const("#{described_class}::LISTING_RANGE_ARTIFACTS", 2)
    end

    it 'splits jobs into ranges in key order, bounded by the next range' do
      ranges = described_class.plan_day_ranges('p/2026_01_01/', { 9 => 1, 10 => 1, 100 => 2, 2 => 1 })

      # Key order is "10/", "100/", "2/", "9/"
      expect(ranges).to eq([
        { start_after: nil, stop_before: 'p/2026_01_01/2/', job_ids: [10, 100] },
        { start_after: 'p/2026_01_01/2.', stop_before: nil, job_ids: [2, 9] }
      ])
    end
  end

  it 'refuses a shard index outside the shard count' do
    expect { described_class.new(data_types: data_types, shard_index: 2, shard_count: 2) }
      .to raise_error(ArgumentError)
  end

  it 'refuses pipeline artifacts in another bucket than job artifacts' do
    allow(Ci::PipelineArtifactUploader).to receive(:object_store_options)
      .and_return(Struct.new(:remote_directory, :bucket_prefix).new('other', nil))

    expect { planner }.to raise_error(described_class::Error, /same bucket/)
  end

  it 'plans a small project in the unit of its hash prefix' do
    job_artifact
    pipeline_artifact

    expect(units).to contain_exactly(
      have_attributes(
        prefix: "#{project_hash[0, 2]}/#{project_hash[2]}",
        skip_prefixes: [],
        model_ids: { 'job_artifact' => [job_artifact.id], 'pipeline_artifact' => [pipeline_artifact.id] }
      )
    )
  end

  context 'with only one artifact data type' do
    before do
      job_artifact
      pipeline_artifact
    end

    context 'with job artifacts only' do
      let(:data_types) { %w[job_artifact] }

      it 'plans only job artifact ids' do
        expect(units).to contain_exactly(have_attributes(model_ids: { 'job_artifact' => [job_artifact.id] }))
      end

      it 'plans a large project without a pipeline artifacts unit' do
        stub_const("#{described_class}::LARGE_PROJECT_ARTIFACTS", 0)

        expect(units.map(&:prefix)).not_to include("#{project_prefix}pipelines/")
        expect(units.flat_map { |unit| unit.model_ids.keys }.uniq).to eq(%w[job_artifact])
      end
    end

    context 'with pipeline artifacts only' do
      let(:data_types) { %w[pipeline_artifact] }

      it 'plans only pipeline artifact ids' do
        expect(units).to contain_exactly(have_attributes(model_ids: { 'pipeline_artifact' => [pipeline_artifact.id] }))
      end

      it 'plans a large project with only its pipeline artifacts unit' do
        stub_const("#{described_class}::LARGE_PROJECT_ARTIFACTS", 0)

        expect(units).to contain_exactly(
          have_attributes(skip_prefixes: [project_prefix], model_ids: { 'pipeline_artifact' => [] }),
          have_attributes(prefix: "#{project_prefix}pipelines/",
            model_ids: { 'pipeline_artifact' => [pipeline_artifact.id] })
        )
      end
    end
  end

  it 'reads the artifact ids of a project in batches' do
    stub_const("#{described_class}::BATCH_SIZE", 1)
    job_artifacts = create_list(:ci_build, 2, project: project)
      .map { |build| create(:ci_job_artifact, :archive, job: build) }
    pipeline_artifacts = create_list(:ci_pipeline, 2, project: project)
      .map { |pipeline| create(:ci_pipeline_artifact, pipeline: pipeline) }

    expect(units).to contain_exactly(have_attributes(model_ids: {
      'job_artifact' => match_array(job_artifacts.map(&:id)),
      'pipeline_artifact' => match_array(pipeline_artifacts.map(&:id))
    }))
  end

  it 'only plans the units of this shard' do
    job_artifact
    unit_index = project_hash[0, described_class::UNIT_HEX_LENGTH].to_i(16)

    other = described_class.new(data_types: data_types, shard_index: (unit_index + 1) % 2, shard_count: 2)
    own = described_class.new(data_types: data_types, shard_index: unit_index % 2, shard_count: 2)

    expect(other.each_unit.flat_map { |unit| unit.model_ids['job_artifact'] }).not_to include(job_artifact.id)
    expect(own.each_unit.flat_map { |unit| unit.model_ids['job_artifact'] }).to include(job_artifact.id)
  end

  context 'with a large project' do
    before do
      stub_const("#{described_class}::LARGE_PROJECT_ARTIFACTS", 0)
    end

    it 'skips the project in its unit and plans it per day and for its pipeline artifacts' do
      job_artifact
      pipeline_artifact
      day = job_artifact.created_at.utc.strftime('%Y_%m_%d')

      expect(units).to contain_exactly(
        have_attributes(skip_prefixes: [project_prefix],
          model_ids: { 'job_artifact' => [], 'pipeline_artifact' => [] }),
        have_attributes(prefix: "#{project_prefix}#{day}/", start_after: nil, stop_before: nil,
          model_ids: { 'job_artifact' => [job_artifact.id] }),
        have_attributes(prefix: "#{project_prefix}pipelines/",
          model_ids: { 'pipeline_artifact' => [pipeline_artifact.id] })
      )
    end

    it 'adds up the counts of a job whose artifacts fall in different id batches' do
      stub_const("#{described_class}::BATCH_SIZE", 1)
      stub_const("#{described_class}::LISTING_RANGE_ARTIFACTS", 2)
      other = create(:ci_job_artifact, :metadata, job: job_artifact.job, created_at: job_artifact.created_at)
      day_prefix = "#{project_prefix}#{job_artifact.created_at.utc.strftime('%Y_%m_%d')}/"

      expect(described_class).to receive(:plan_day_ranges)
        .with(day_prefix, { job_artifact.job_id => 2 }).and_call_original

      expect(units).to include(have_attributes(prefix: day_prefix,
        model_ids: { 'job_artifact' => contain_exactly(job_artifact.id, other.id) }))
    end

    it 'plans direct upload final paths by their directory' do
      job_artifact.update_column(:file_final_path, "#{project_prefix}@final/ab/cd/rest")

      expect(units).to include(
        have_attributes(prefix: "#{project_prefix}@final/ab/", model_ids: { 'job_artifact' => [job_artifact.id] })
      )
    end
  end

  context 'with LARGE_PROJECT_ARTIFACTS at 2' do
    before do
      stub_const("#{described_class}::LARGE_PROJECT_ARTIFACTS", 2)
    end

    def create_artifacts(target, count)
      create_list(:ci_build, count, project: target).map { |build| create(:ci_job_artifact, :archive, job: build) }
    end

    it 'keeps a project with 2 artifacts in its unit and plans one with 3 on its own' do
      small = create_artifacts(project, 2)
      large_project = create(:project)
      large = create_artifacts(large_project, 3)
      large_hash = Digest::SHA2.hexdigest(large_project.id.to_s)
      large_prefix = "#{large_hash[0, 2]}/#{large_hash[2, 2]}/#{large_hash}/"

      planned = units
      skipped = planned.flat_map { |unit| Array(unit.skip_prefixes) }

      expect(skipped).to include(large_prefix)
      expect(skipped).not_to include(project_prefix)
      expect(planned.find { |unit| unit.prefix == "#{project_hash[0, 2]}/#{project_hash[2]}" }
        .model_ids['job_artifact']).to include(*small.map(&:id))
      expect(planned.select { |unit| unit.prefix.start_with?(large_prefix) }
        .flat_map { |unit| unit.model_ids['job_artifact'].to_a }).to match_array(large.map(&:id))
    end
  end

  context 'with merge request diffs' do
    let(:data_types) { %w[merge_request_diff] }

    before do
      stub_external_diffs_object_storage(ExternalDiffUploader)
    end

    it 'plans an external diff under its merge request id prefix' do
      diff = create(:merge_request).merge_request_diff
      diff.update_column(:stored_externally, true)
      mr_id = diff.merge_request_id
      prefix = mr_id < 100 ? "merge_request_diffs/mr-#{mr_id}/" : "merge_request_diffs/mr-#{mr_id.to_s[0, 3]}"

      expect(units).to include(have_attributes(prefix: prefix, model_ids: { 'merge_request_diff' => [diff.id] }))
    end

    it 'only plans the merge request id prefixes of this shard' do
      diff = create(:merge_request, id: 12_345).merge_request_diff
      diff.update_column(:stored_externally, true)
      # Index 0 is the units of the ids below 100, then one index per 3 digit prefix from 100
      prefix_index = 123 - 100 + 1
      own = described_class.new(data_types: data_types, shard_index: prefix_index % 2, shard_count: 2)
      other = described_class.new(data_types: data_types, shard_index: (prefix_index + 1) % 2, shard_count: 2)

      expect(own.each_unit.map(&:prefix)).to include('merge_request_diffs/mr-123')
      expect(other.each_unit.map(&:prefix)).not_to include('merge_request_diffs/mr-123')
    end

    it 'plans a diff stored in the database too, for the marker to count' do
      diff = create(:merge_request).merge_request_diff
      diff.update_column(:stored_externally, false)

      expect(units.flat_map { |unit| unit.model_ids['merge_request_diff'] }).to include(diff.id)
    end

    it 'reads a long merge request id in batches under its 3 digit prefix' do
      stub_const("#{described_class}::MERGE_REQUEST_ID_BATCH_SIZE", 7)
      diff = create(:merge_request, id: 12_345).merge_request_diff
      diff.update_column(:stored_externally, true)

      expect(units).to include(
        have_attributes(prefix: 'merge_request_diffs/mr-123', model_ids: { 'merge_request_diff' => [diff.id] })
      )
    end
  end
end
