# frozen_string_literal: true

require 'spec_helper'

RSpec.describe BulkImports::FinishBatchedRelationExportWorker, feature_category: :importers do
  let(:export) { create(:bulk_import_export, :started) }
  let(:batch) { create(:bulk_import_export_batch, :finished, export: export) }
  let(:export_id) { export.id }
  let(:job_args) { [export_id] }

  describe '#perform' do
    context 'when the offline export is canceled' do
      let(:export) { create(:bulk_import_export, :started, offline_export: create(:offline_export, :canceled)) }

      it 'does not finish or re-enqueue the export' do
        expect(described_class).not_to receive(:perform_in)
        expect(Gitlab::Cache::Import::Caching).not_to receive(:expire)

        expect { described_class.new.perform(export.id) }.not_to change { export.reload.status }
      end
    end

    it_behaves_like 'an idempotent worker' do
      it 'marks export as finished and expires batches cache', :aggregate_failures do
        allow(Gitlab::Cache::Import::Caching).to receive(:expire)

        batch_cache_key = BulkImports::BatchedRelationExportService.cache_key(export.id, batch.id)
        expect(Gitlab::Cache::Import::Caching).to receive(:expire).with(batch_cache_key, 0)

        batch_size_cache_key = BulkImports::BatchedRelationExportService.batch_size_cache_key(export.id)
        expect(Gitlab::Cache::Import::Caching).to receive(:expire).with(batch_size_cache_key, 0)

        perform_multiple(job_args)

        expect(export.reload.finished?).to be(true)
      end

      it 'does not write offline relation metadata' do
        expect(Import::Clients::ObjectStorage).not_to receive(:new)

        perform_multiple(job_args)
      end

      context 'when export is for an offline transfer' do
        let_it_be(:offline_export) { create(:offline_export, :with_configuration) }
        let_it_be(:project) { create(:project) }

        let(:configuration) { offline_export.configuration }
        let(:export) do
          create(:bulk_import_export, :started, project: project, offline_export: offline_export,
            relation: 'issues', total_objects_count: 7)
        end

        let(:storage) { Fog::Storage.new(provider: 'AWS', **configuration.object_storage_credentials) }
        let(:directory) { storage.directories.new(key: configuration.bucket) }
        let(:metadata_key) { "#{configuration.export_prefix}/project_#{project.id}/metadata/issues.json" }

        before do
          stub_object_storage(
            connection_params: { provider: configuration.provider }.merge(configuration.object_storage_credentials),
            remote_directory: configuration.bucket
          )
        end

        it 'writes the relation metadata and marks export as finished', :aggregate_failures do
          perform_multiple(job_args)

          file = directory.files.get(metadata_key)

          expect(Gitlab::Json.safe_parse(file.body)).to eq('status' => 'finished', 'total_objects_count' => 7)
          expect(export.reload.finished?).to be(true)
        end
      end

      context 'when export is finished' do
        let(:export) { create(:bulk_import_export, :finished) }

        it 'returns without updating export' do
          perform_multiple(job_args)

          expect(export.reload.finished?).to be(true)
        end
      end

      context 'when export is failed' do
        let(:export) { create(:bulk_import_export, :failed) }

        it 'returns without updating export' do
          perform_multiple(job_args)

          expect(export.reload.failed?).to be(true)
        end
      end

      shared_examples 'reenqueues itself' do
        it 'reenqueues itself' do
          expect(described_class).to receive(:perform_in).twice.with(described_class::REENQUEUE_DELAY, export.id)

          perform_multiple(job_args)

          expect(export.reload.started?).to be(true)
        end
      end

      context 'when export has started' do
        before do
          create(:bulk_import_export_batch, :started, export: export)
        end

        it_behaves_like 'reenqueues itself'
      end

      context 'when export has been created' do
        before do
          create(:bulk_import_export_batch, :created, export: export)
        end

        it_behaves_like 'reenqueues itself'
      end

      context 'when export timed out' do
        it 'marks export as failed' do
          expect(export.reload.failed?).to be(false)
          expect(batch.reload.failed?).to be(false)

          export.update!(updated_at: 1.day.ago)

          perform_multiple(job_args)

          expect(export.reload.failed?).to be(true)
          expect(batch.reload.failed?).to be(true)
        end
      end

      context 'when export is missing' do
        let(:export_id) { nil }

        it 'returns' do
          expect(described_class).not_to receive(:perform_in)

          perform_multiple(job_args)
        end
      end
    end

    context 'when writing the offline relation metadata fails' do
      let(:offline_export) { create(:offline_export, :with_configuration) }
      let(:export) { create(:bulk_import_export, :started, offline_export: offline_export, relation: 'labels') }

      before do
        allow_next_instance_of(Import::Offline::Exports::WriteRelationMetadataService) do |service|
          allow(service).to receive(:execute).and_raise(Import::Clients::ObjectStorage::UploadError)
        end
      end

      it 'raises the error and leaves the export started', :aggregate_failures do
        expect { described_class.new.perform(export_id) }.to raise_error(Import::Clients::ObjectStorage::UploadError)

        expect(export.reload.started?).to be(true)
      end
    end
  end
end
