# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Import::Offline::Exports::WriteRelationMetadataService, feature_category: :importers do
  describe '#execute' do
    let_it_be(:offline_export) { create(:offline_export, :started, :with_configuration) }
    let_it_be(:project) { create(:project) }

    let(:configuration) { offline_export.configuration }
    let(:export) do
      create(:bulk_import_export, :finished, project: project, offline_export: offline_export,
        relation: 'issues', total_objects_count: 42)
    end

    let(:object_key) { "#{configuration.export_prefix}/project_#{project.id}/metadata/issues.json" }
    let(:storage) { Fog::Storage.new(provider: 'AWS', **configuration.object_storage_credentials) }
    let(:directory) { storage.directories.new(key: configuration.bucket) }

    subject(:service) { described_class.new(export) }

    before do
      stub_object_storage(
        connection_params: { provider: configuration.provider }.merge(configuration.object_storage_credentials),
        remote_directory: configuration.bucket
      )
    end

    it 'uploads the relation metadata to object storage', :aggregate_failures do
      expect(service.execute).to be_success

      file = directory.files.get(object_key)

      expect(file).to be_present
      expect(Gitlab::Json.safe_parse(file.body)).to eq('status' => 'finished', 'total_objects_count' => 42)
    end

    it 'removes the temp directory' do
      tmpdirs = -> { Dir.glob(File.join(Dir.tmpdir, "#{described_class::TMPDIR_SEGMENT}*")) }

      expect { service.execute }.not_to change { tmpdirs.call }
    end

    context 'when the export is not part of an offline export' do
      let(:export) { create(:bulk_import_export, :finished, project: project, relation: 'issues') }

      it 'returns an error and uploads nothing', :aggregate_failures do
        expect(Import::Clients::ObjectStorage).not_to receive(:new)

        response = service.execute

        expect(response).to be_error
        expect(response.message).to eq('Export is not part of an offline export')
      end
    end

    context 'when the upload URL is blocked' do
      before do
        allow(::Gitlab::HTTP_V2::UrlBlocker).to receive(:validate!)
          .and_raise(::Gitlab::HTTP_V2::UrlBlocker::BlockedUrlError, 'Blocked')
      end

      it 'raises the error and uploads nothing', :aggregate_failures do
        expect { service.execute }.to raise_error(::Gitlab::HTTP_V2::UrlBlocker::BlockedUrlError)

        expect(directory.files.get(object_key)).to be_nil
      end
    end

    context 'when the upload fails' do
      it 'propagates the exception for Sidekiq retry' do
        allow_next_instance_of(Import::Clients::ObjectStorage) do |client|
          allow(client).to receive(:store_file).and_raise(Import::Clients::ObjectStorage::UploadError, 'Upload failed')
        end

        expect { service.execute }.to raise_error(Import::Clients::ObjectStorage::UploadError, 'Upload failed')
      end
    end
  end
end
