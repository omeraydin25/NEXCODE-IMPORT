# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Import::Offline::ExportStatus, :clean_gitlab_redis_shared_state, feature_category: :importers do
  let_it_be_with_reload(:offline_import) { create(:bulk_import, configuration: nil, offline_configuration: nil) }
  let_it_be_with_reload(:entity) do
    create(:bulk_import_entity, :group_entity, :with_portable, bulk_import: offline_import)
  end

  let_it_be(:tracker) do
    create(:bulk_import_tracker, entity: entity, pipeline_name: BulkImports::Common::Pipelines::LabelsPipeline.to_s)
  end

  let_it_be(:configuration) do
    create(
      :import_offline_configuration,
      bulk_import: offline_import,
      entity_prefix_mapping: {
        entity.source_full_path => "group_#{entity.namespace_id}"
      }
    )
  end

  let(:relation) { 'labels' }
  let(:batch_keys) { [] }
  let(:relation_metadata) { nil }
  let(:export_and_entity_prefix) { "#{configuration.export_prefix}/group_#{entity.namespace_id}" }
  let(:batch_prefix) { "#{export_and_entity_prefix}/#{relation}" }
  let(:relation_metadata_key) { "#{export_and_entity_prefix}/metadata/#{relation}.json" }
  let(:storage) { Fog::Storage.new(provider: 'AWS', **configuration.object_storage_credentials) }
  let(:directory) { storage.directories.new(key: configuration.bucket) }

  subject(:export_status) { described_class.new(tracker, relation) }

  before do
    stub_object_storage(
      connection_params: { provider: configuration.provider }.merge(configuration.object_storage_credentials),
      remote_directory: configuration.bucket
    )

    batch_keys.each do |key|
      directory.files.create(key: key, body: 'file content') # rubocop:disable Rails/SaveBang -- fog file collections do not use ActiveRecord
    end

    if relation_metadata
      directory.files.create(key: relation_metadata_key, body: relation_metadata) # rubocop:disable Rails/SaveBang -- fog file collections do not use ActiveRecord
    end
  end

  describe '#in_progress?' do
    it 'always returns false' do
      expect(export_status.in_progress?).to be(false)
    end
  end

  describe '#waiting_on_export?' do
    it 'always returns false' do
      expect(export_status.waiting_on_export?).to be(false)
    end
  end

  describe '#batched?' do
    context 'when there are batched relation files' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_2.ndjson.gz"
        ]
      end

      it 'returns true' do
        expect(export_status.batched?).to be(true)
      end
    end

    context 'when there is one batched relation file' do
      let(:batch_keys) { ["#{batch_prefix}/batch_1.ndjson.gz"] }

      it 'returns true' do
        expect(export_status.batched?).to be(true)
      end
    end

    context 'when there is an unbatched file' do
      let(:batch_keys) { ["#{export_and_entity_prefix}/#{relation}.ndjson.gz"] }

      it 'returns false' do
        expect(export_status.batched?).to be(false)
      end

      context 'when the relation metadata reports a finished export with zero objects' do
        let(:relation_metadata) { { status: 'finished', total_objects_count: 0 }.to_json }

        it 'returns false' do
          expect(export_status.batched?).to be(false)
        end
      end
    end

    context 'when there are batched relation files and an unbatched relation file' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_2.ndjson.gz",
          "#{export_and_entity_prefix}/#{relation}.ndjson.gz"
        ]
      end

      it 'returns true' do
        expect(export_status.batched?).to be(true)
      end
    end

    context 'when there are batched relation files and an unknown file' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_2.ndjson.gz",
          "#{batch_prefix}/unknown_1.ndjson.gz"
        ]
      end

      it 'prioritizes batched files by returning true' do
        expect(export_status.batched?).to be(true)
      end
    end

    context 'when there is an unknown file and an unbatched relation files' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/unknown_1.ndjson.gz",
          "#{export_and_entity_prefix}/#{relation}.ndjson.gz"
        ]
      end

      it 'returns false' do
        expect(export_status.batched?).to be(false)
      end
    end

    context 'when there are multiple unknown files' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/unknown_1.ndjson.gz",
          "#{batch_prefix}/unknown_2.ndjson.gz"
        ]
      end

      it 'returns false' do
        expect(export_status.batched?).to be(false)
      end
    end

    context 'when there is one unknown file' do
      let(:batch_keys) { ["#{batch_prefix}/unknown_1.ndjson.gz"] }

      it 'returns false' do
        expect(export_status.batched?).to be(false)
      end
    end

    context 'when no files are found' do
      it 'returns false' do
        expect(export_status.batched?).to be(false)
      end

      context 'when the relation metadata reports a finished export with zero objects' do
        let(:relation_metadata) { { status: 'finished', total_objects_count: 0 }.to_json }

        it 'returns true' do
          expect(export_status.batched?).to be(true)
        end
      end
    end
  end

  describe '#batches_count' do
    context 'when there are batched relation files' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_2.ndjson.gz",
          "#{batch_prefix}/batch_3.ndjson.gz"
        ]
      end

      it 'returns the number of batch files' do
        expect(export_status.batches_count).to eq(3)
      end

      context 'when the relation metadata reports a finished export with zero objects' do
        let(:relation_metadata) { { status: 'finished', total_objects_count: 0 }.to_json }

        it 'returns the number of batch files' do
          expect(export_status.batches_count).to eq(3)
        end
      end
    end

    context 'when missing some batched relation files' do
      let(:batch_keys) { ["#{batch_prefix}/batch_3.ndjson.gz"] }

      it 'returns the number of batch files found' do
        expect(export_status.batches_count).to eq(1)
      end
    end

    context 'when the relation is not batched' do
      let(:batch_keys) { ["#{export_and_entity_prefix}/#{relation}.ndjson.gz"] }

      it 'returns 0' do
        expect(export_status.batches_count).to eq(0)
      end
    end

    context 'when there are batched relation files and an unbatched relation file' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_2.ndjson.gz",
          "#{export_and_entity_prefix}/#{relation}.ndjson.gz"
        ]
      end

      it 'returns only the count of batch files' do
        expect(export_status.batches_count).to eq(2)
      end
    end

    context 'when there are batched relation files and an unknown file' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_2.ndjson.gz",
          "#{batch_prefix}/unknown_1.ndjson.gz"
        ]
      end

      it 'returns only the count of batch files' do
        expect(export_status.batches_count).to eq(2)
      end
    end

    context 'when there are batched relation files, missing batch files, and an unknown file' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_3.ndjson.gz",
          "#{batch_prefix}/unknown_1.ndjson.gz"
        ]
      end

      it 'returns the number of batch files found' do
        expect(export_status.batches_count).to eq(2)
      end
    end

    context 'when there is an unknown file and an unbatched relation files' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/unknown_1.ndjson.gz",
          "#{export_and_entity_prefix}/#{relation}.ndjson.gz"
        ]
      end

      it 'returns 0' do
        expect(export_status.batches_count).to eq(0)
      end
    end

    context 'when there are unknown files' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/unknown_1.ndjson.gz",
          "#{batch_prefix}/unknown_2.ndjson.gz"
        ]
      end

      it 'returns 0' do
        expect(export_status.batches_count).to eq(0)
      end
    end

    context 'when no files are found' do
      it 'returns 0' do
        expect(export_status.batches_count).to eq(0)
      end

      context 'when the relation metadata reports a finished export with zero objects' do
        let(:relation_metadata) { { status: 'finished', total_objects_count: 0 }.to_json }

        it 'returns 0' do
          expect(export_status.batches_count).to eq(0)
        end
      end
    end
  end

  describe '#all_batch_numbers' do
    context 'when batched' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_5.ndjson.gz",
          "#{batch_prefix}/batch_1000.ndjson.gz",
          "#{batch_prefix}/batch_2.ndjson.gz",
          "#{batch_prefix}/unknown_1.ndjson.gz",
          "#{batch_prefix}/unknown_100.ndjson.gz"
        ]
      end

      it 'returns a sorted array of batch numbers present in batched object keys' do
        expect(export_status.all_batch_numbers).to eq([1, 2, 5, 1000])
      end
    end

    context 'when not batched' do
      let(:batch_keys) { ["#{export_and_entity_prefix}/#{relation}.ndjson.gz"] }

      it 'returns an empty array' do
        expect(export_status.all_batch_numbers).to be_empty
      end
    end

    context 'when no files are found and the relation metadata reports zero objects' do
      let(:relation_metadata) { { status: 'finished', total_objects_count: 0 }.to_json }

      it 'returns an empty array' do
        expect(export_status.all_batch_numbers).to be_empty
      end
    end
  end

  describe '#batch_error' do
    let(:batch_keys) do
      [
        "#{batch_prefix}/batch_1.ndjson.gz",
        "#{batch_prefix}/batch_2.ndjson.gz",
        "#{batch_prefix}/unknown_3.ndjson.gz"
      ]
    end

    context 'when batch is not present' do
      it 'returns a missing batch file error' do
        expect(export_status.batch_error(3)).to eq(
          "Export relation batch file not found for relation: #{relation}, batch: 3"
        )
      end
    end

    context 'when batch is present' do
      it 'returns nil' do
        expect(export_status.batch_error(1)).to be_nil
      end
    end

    context 'when no files are found and the relation metadata reports zero objects' do
      let(:batch_keys) { [] }
      let(:relation_metadata) { { status: 'finished', total_objects_count: 0 }.to_json }

      it 'returns a missing batch file error' do
        expect(export_status.batch_error(1)).to eq(
          "Export relation batch file not found for relation: #{relation}, batch: 1"
        )
      end
    end
  end

  describe '#failed?' do
    context 'when there are batched relation files' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_2.ndjson.gz"
        ]
      end

      it 'returns false' do
        expect(export_status.failed?).to be(false)
      end
    end

    context 'when there is one batched relation file' do
      let(:batch_keys) { ["#{batch_prefix}/batch_1.ndjson.gz"] }

      it 'returns false' do
        expect(export_status.failed?).to be(false)
      end
    end

    context 'when missing some batched relation files' do
      let(:batch_keys) { ["#{batch_prefix}/batch_3.ndjson.gz"] }

      it 'returns false' do
        expect(export_status.failed?).to be(false)
      end
    end

    context 'when there is an unbatched file' do
      let(:batch_keys) { ["#{export_and_entity_prefix}/#{relation}.ndjson.gz"] }

      it 'returns false' do
        expect(export_status.failed?).to be(false)
      end
    end

    context 'when there are batched relation files and an unbatched relation file' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_2.ndjson.gz",
          "#{export_and_entity_prefix}/#{relation}.ndjson.gz"
        ]
      end

      it 'returns false' do
        expect(export_status.failed?).to be(false)
      end
    end

    context 'when there are batched relation files and an unknown file' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_2.ndjson.gz",
          "#{batch_prefix}/unknown_1.ndjson.gz"
        ]
      end

      it 'returns false' do
        expect(export_status.failed?).to be(false)
      end
    end

    context 'when there is an unknown file and an unbatched relation files' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/unknown_1.ndjson.gz",
          "#{export_and_entity_prefix}/#{relation}.ndjson.gz"
        ]
      end

      it 'returns false' do
        expect(export_status.failed?).to be(false)
      end
    end

    context 'when there are no files matching batched or unbatched key patterns' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/unknown_1.ndjson.gz",
          "#{batch_prefix}/unknown_2.ndjson.gz"
        ]
      end

      it 'returns true' do
        expect(export_status.failed?).to be(true)
      end
    end

    context 'when no files are found' do
      it 'returns true' do
        expect(export_status.failed?).to be(true)
      end

      context 'when the relation metadata reports a finished export with zero objects' do
        let(:relation_metadata) { { status: 'finished', total_objects_count: 0 }.to_json }

        it 'returns false' do
          expect(export_status.failed?).to be(false)
        end
      end

      context 'when the relation metadata reports a finished export with objects' do
        let(:relation_metadata) { { status: 'finished', total_objects_count: 3 }.to_json }

        it 'returns true' do
          expect(export_status.failed?).to be(true)
        end
      end

      context 'when the relation metadata reports zero objects for an unfinished export' do
        let(:relation_metadata) { { status: 'started', total_objects_count: 0 }.to_json }

        it 'returns true' do
          expect(export_status.failed?).to be(true)
        end
      end
    end
  end

  describe '#error' do
    context 'when there are batched relation files' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_2.ndjson.gz"
        ]
      end

      it 'returns nil' do
        expect(export_status.error).to be_nil
      end
    end

    context 'when there is one batched relation file' do
      let(:batch_keys) { ["#{batch_prefix}/batch_1.ndjson.gz"] }

      it 'returns nil' do
        expect(export_status.error).to be_nil
      end
    end

    context 'when missing some batched relation files' do
      let(:batch_keys) { ["#{batch_prefix}/batch_3.ndjson.gz"] }

      it 'returns nil' do
        expect(export_status.error).to be_nil
      end
    end

    context 'when there is an unbatched file' do
      let(:batch_keys) { ["#{export_and_entity_prefix}/#{relation}.ndjson.gz"] }

      it 'returns nil' do
        expect(export_status.error).to be_nil
      end
    end

    context 'when there are batched relation files and an unbatched relation file' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_2.ndjson.gz",
          "#{export_and_entity_prefix}/#{relation}.ndjson.gz"
        ]
      end

      it 'returns nil' do
        expect(export_status.error).to be_nil
      end
    end

    context 'when there are batched relation files and an unknown file' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_2.ndjson.gz",
          "#{batch_prefix}/unknown_1.ndjson.gz"
        ]
      end

      it 'returns nil' do
        expect(export_status.error).to be_nil
      end
    end

    context 'when there is an unknown file and an unbatched relation files' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/unknown_1.ndjson.gz",
          "#{export_and_entity_prefix}/#{relation}.ndjson.gz"
        ]
      end

      it 'returns nil' do
        expect(export_status.error).to be_nil
      end
    end

    context 'when there are no files matching batched or unbatched key patterns' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/unknown_1.ndjson.gz",
          "#{batch_prefix}/unknown_2.ndjson.gz"
        ]
      end

      it 'returns missing relation error' do
        expect(export_status.error).to eq("Export files not found for relation: #{relation}")
      end
    end

    context 'when no files are found' do
      it 'returns true' do
        expect(export_status.error).to eq("Export files not found for relation: #{relation}")
      end

      context 'when the relation metadata reports a finished export with zero objects' do
        let(:relation_metadata) { { status: 'finished', total_objects_count: 0 }.to_json }

        it 'returns nil' do
          expect(export_status.error).to be_nil
        end
      end
    end
  end

  describe '#batch_failed?' do
    context 'when batch_number is present in batched relation keys' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_2.ndjson.gz",
          "#{batch_prefix}/batch_3.ndjson.gz"
        ]
      end

      it 'returns false' do
        expect(export_status.batch_failed?(2)).to be(false)
      end
    end

    context 'when batch_number is not present in batched relation keys' do
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_3.ndjson.gz",
          "#{batch_prefix}/unknown_2.ndjson.gz",
          "#{export_and_entity_prefix}/milestones/batch_2.ndjson.gz"
        ]
      end

      it 'returns true' do
        expect(export_status.batch_failed?(2)).to be(true)
      end
    end

    context 'when batch_number is less than 1' do
      let(:batch_keys) { ["#{batch_prefix}/batch_1.ndjson.gz"] }

      it 'raises ArgumentError' do
        expect { export_status.batch_failed?(0) }.to raise_error(
          ArgumentError, 'Batch number (0) must be >= 1'
        )
      end
    end
  end

  describe '#total_objects_count' do
    let(:batch_keys) { ["#{export_and_entity_prefix}/#{relation}.ndjson.gz"] }

    context 'when the relation metadata file is present' do
      let(:relation_metadata) { { status: 'finished', total_objects_count: 12 }.to_json }

      it 'returns the count from the relation metadata' do
        expect(export_status.total_objects_count).to eq(12)
      end
    end

    context 'when the relation metadata file is missing' do
      it 'returns 0' do
        expect(export_status.total_objects_count).to eq(0)
      end
    end

    context 'when the pipeline does not extract from export files' do
      let(:tracker) do
        create(:bulk_import_tracker, entity: entity,
          pipeline_name: BulkImports::Groups::Pipelines::SubgroupEntitiesPipeline.to_s)
      end

      it 'returns 0 without reading the bucket' do
        expect_next_instance_of(Import::Clients::ObjectStorage) do |client|
          expect(client).not_to receive(:object_keys_for_prefix)
          expect(client).not_to receive(:stream)
        end

        expect(export_status.total_objects_count).to eq(0)
      end
    end

    context 'when the relation metadata file is not valid JSON' do
      let(:relation_metadata) { 'not json' }

      it 'returns 0' do
        expect(export_status.total_objects_count).to eq(0)
      end

      context 'when no files are found' do
        let(:batch_keys) { [] }

        it 'falls back to the missing relation error', :aggregate_failures do
          expect(export_status.total_objects_count).to eq(0)
          expect(export_status.error).to eq("Export files not found for relation: #{relation}")
        end
      end
    end

    context 'when total_objects_count does not fit a bigint column' do
      let(:relation_metadata) do
        { status: 'finished', total_objects_count: Gitlab::Database::MAX_BIGINT_VALUE + 1 }.to_json
      end

      it 'returns 0' do
        expect(export_status.total_objects_count).to eq(0)
      end
    end

    context 'when the relation metadata download fails for a reason other than a missing object' do
      let(:relation_metadata) { { status: 'finished', total_objects_count: 12 }.to_json }

      before do
        allow_next_instance_of(Import::Clients::ObjectStorage) do |client|
          allow(client).to receive(:stream).and_raise(Import::Clients::ObjectStorage::DownloadError, 'boom')
        end
      end

      it 'raises the error' do
        expect { export_status.total_objects_count }
          .to raise_error(Import::Clients::ObjectStorage::DownloadError, 'boom')
      end
    end

    context 'when the relation metadata URL is blocked' do
      let(:relation_metadata) { { status: 'finished', total_objects_count: 12 }.to_json }

      before do
        allow(::Gitlab::HTTP_V2::UrlBlocker).to receive(:validate!).and_call_original
        allow(::Gitlab::HTTP_V2::UrlBlocker).to receive(:validate!)
          .with(a_string_ending_with("/metadata/#{relation}.json"), any_args)
          .and_raise(::Gitlab::HTTP_V2::UrlBlocker::BlockedUrlError, 'Blocked')
      end

      it 'raises the error' do
        expect { export_status.total_objects_count }
          .to raise_error(::Gitlab::HTTP_V2::UrlBlocker::BlockedUrlError, 'Blocked')
      end
    end

    context 'when the relation metadata file is not a JSON object' do
      let(:relation_metadata) { [1, 2].to_json }

      it 'returns 0' do
        expect(export_status.total_objects_count).to eq(0)
      end
    end

    context 'when total_objects_count is not a positive integer' do
      let(:relation_metadata) { { status: 'finished', total_objects_count: '12' }.to_json }

      it 'returns 0' do
        expect(export_status.total_objects_count).to eq(0)
      end
    end

    context 'when total_objects_count is negative' do
      let(:relation_metadata) { { status: 'finished', total_objects_count: -1 }.to_json }

      it 'returns 0' do
        expect(export_status.total_objects_count).to eq(0)
      end
    end

    context 'when the relation metadata file is too large' do
      let(:relation_metadata) do
        { status: 'finished', total_objects_count: 12, padding: 'a' * described_class::RELATION_METADATA_MAX_SIZE }
          .to_json
      end

      it 'returns 0' do
        expect(export_status.total_objects_count).to eq(0)
      end
    end

    context 'when the cached status predates the relation metadata' do
      before do
        Gitlab::Cache::Import::Caching.write(
          format(described_class::OFFLINE_CACHE_KEY, entity_id: entity.id, relation: relation),
          { 'batched' => false, 'batch_numbers' => [] }.to_json
        )
      end

      it 'returns 0' do
        expect(export_status.total_objects_count).to eq(0)
      end
    end
  end

  describe 'missing batch file warnings' do
    let(:import_logger) { instance_double(BulkImports::Logger, warn: nil) }
    let(:batch_numbers) { [1, 2, 4] }
    let(:batch_keys) { batch_numbers.map { |number| "#{batch_prefix}/batch_#{number}.ndjson.gz" } }

    before do
      allow(BulkImports::Logger).to receive(:build).and_return(import_logger)
      allow(import_logger).to receive(:with_tracker).with(tracker).and_return(import_logger)
    end

    shared_examples 'a missing batch warning' do
      it 'warns with the missing batch count without failing the export or changing the batches' do
        expect(import_logger).to receive(:with_tracker).with(tracker).and_return(import_logger)
        expect(import_logger).to receive(:warn).with(
          message: 'Potentially missing relation batch files',
          relation: relation,
          missing_batches_count: missing_batches_count
        )

        expect(export_status.all_batch_numbers).to eq(batch_numbers.sort)
        expect(export_status.failed?).to be(false)
      end
    end

    context 'when a batch is missing between existing batches' do
      let(:missing_batches_count) { 1 }

      it_behaves_like 'a missing batch warning'
    end

    context 'when the initial batches are missing' do
      let(:batch_numbers) { [3] }
      let(:missing_batches_count) { 2 }

      it_behaves_like 'a missing batch warning'
    end

    context 'when there are multiple gaps' do
      let(:batch_numbers) { [1, 4, 7] }
      let(:missing_batches_count) { 4 }

      it_behaves_like 'a missing batch warning'
    end

    context 'when a batch number is repeated and another is missing' do
      let(:batch_numbers) { [1, 1, 3] }
      let(:missing_batches_count) { 1 }
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson",
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_3.ndjson.gz"
        ]
      end

      it_behaves_like 'a missing batch warning'
    end

    context 'when the final batch number is very large' do
      let(:batch_numbers) { [1, 1_000_000_000] }
      let(:missing_batches_count) { 999_999_998 }

      it_behaves_like 'a missing batch warning'
    end

    shared_examples 'no missing batch warning' do
      it 'reads the batches without logging a warning' do
        expect(import_logger).not_to receive(:warn)

        expect(export_status.batched?).to be(true)
        expect(export_status.all_batch_numbers).to eq(expected_batch_numbers)
      end
    end

    context 'when all batches are present in lexicographic order' do
      let(:batch_numbers) { (1..12).to_a }
      let(:expected_batch_numbers) { batch_numbers }

      it_behaves_like 'no missing batch warning'
    end

    context 'when there is a single complete batch' do
      let(:batch_numbers) { [1] }
      let(:expected_batch_numbers) { [1] }

      it_behaves_like 'no missing batch warning'
    end

    context 'when batch numbers are repeated with different extensions' do
      let(:expected_batch_numbers) { [1, 1, 2] }
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson",
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_2.ndjson.gz"
        ]
      end

      it_behaves_like 'no missing batch warning'
    end

    context 'when a non-batch key is mixed into a complete set' do
      let(:expected_batch_numbers) { [1, 2] }
      let(:batch_keys) do
        [
          "#{batch_prefix}/batch_1.ndjson.gz",
          "#{batch_prefix}/batch_2.ndjson.gz",
          "#{batch_prefix}/unknown_3.ndjson.gz"
        ]
      end

      it_behaves_like 'no missing batch warning'
    end

    context 'when the relation is not batched' do
      let(:batch_keys) { ["#{export_and_entity_prefix}/#{relation}.ndjson.gz"] }

      it 'does not log a warning' do
        expect(import_logger).not_to receive(:warn)

        expect(export_status.batched?).to be(false)
        expect(export_status.failed?).to be(false)
      end
    end

    context 'when no files are found' do
      let(:batch_keys) { [] }

      it 'does not log a warning' do
        expect(import_logger).not_to receive(:warn)

        expect(export_status.batched?).to be(false)
        expect(export_status.failed?).to be(true)
      end
    end

    it 'warns only when reading the status from the bucket' do
      expect(import_logger).to receive(:warn).once

      2.times { export_status.batched? }
      described_class.new(tracker, relation).batched?
    end
  end

  describe 'caching' do
    let(:batch_keys) do
      [
        "#{batch_prefix}/batch_1.ndjson.gz",
        "#{batch_prefix}/batch_2.ndjson.gz"
      ]
    end

    let(:relation_metadata) { { status: 'finished', total_objects_count: 12 }.to_json }

    it 'caches the status after first access', :aggregate_failures do
      expect_next_instance_of(Import::Clients::ObjectStorage) do |client|
        expect(client).to receive(:object_keys_for_prefix).once.and_call_original
        expect(client).to receive(:stream).once.and_call_original
      end

      2.times { export_status.batched? }
      2.times { export_status.total_objects_count }
    end
  end
end
