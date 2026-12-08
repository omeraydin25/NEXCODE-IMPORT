# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::GithubImport::Importer::NoteAttachmentsImporter, feature_category: :importers do
  let_it_be_with_reload(:project) { create(:project, import_source: 'octo/repo') }

  let(:client) { instance_double(Gitlab::GithubImport::Client, web_endpoint: 'https://github.com') }
  let(:image_url) { 'https://github.com/user-attachments/assets/2d4b9a41-6f3c-4c1e-9b8e-0b7f1e6a3c11' }
  let(:doc_url) { 'https://github.com/octo/repo/files/9020437/notes.txt' }
  let(:record) { create(:issue, project: project, description: "![shot](#{image_url}) [doc](#{doc_url})") }
  let(:continuous_sync) { true }

  subject(:importer) do
    described_class.new(Gitlab::GithubImport::Representation::NoteText.from_db_record(record), project, client)
  end

  before do
    project.build_or_assign_import_data(data: { 'optional_stages' => { 'continuous_sync' => continuous_sync } }).save!
    allow(client).to receive_message_chain(:octokit, :access_token).and_return('token')

    [image_url, doc_url].each do |url|
      path = File.join(Dir.mktmpdir, File.basename(url))
      File.write(path, 'attachment')
      allow(Gitlab::GithubImport::AttachmentsDownloader).to receive(:new)
        .with(url, options: anything, web_endpoint: 'https://github.com')
        .and_return(instance_double(Gitlab::GithubImport::AttachmentsDownloader, perform: File.new(path), delete: nil))
    end
  end

  context 'with a provisioning sync repository' do
    let_it_be_with_reload(:repository) { create(:import_sync_repository, :oauth, project: project) }

    it 'records a mapping for each downloaded attachment' do
      expect { importer.execute }.to change { Upload.count }.by(2)

      image_upload, doc_upload = project.uploads.last(2).sort_by { |u| u.path.end_with?('notes.txt') ? 1 : 0 }
      digest = Import::Sync::AttachmentUpload.method(:url_digest)
      expect(Import::Sync::AttachmentUpload.upload_ids_by_digest(repository: repository, urls: [image_url, doc_url]))
        .to eq(digest.call(image_url) => image_upload.id, digest.call(doc_url) => doc_upload.id)
    end

    context 'when writing a mapping fails' do
      before do
        allow(Import::Sync::AttachmentUpload).to receive(:upsert).and_raise(ActiveRecord::StatementInvalid)
        allow(Gitlab::ErrorTracking).to receive(:track_exception)
      end

      it 'still links each uploaded attachment and tracks the failure' do
        expect { importer.execute }.to change { Upload.count }.by(2)
        expect(record.reload.description).not_to include('github.com')
        expect(Gitlab::ErrorTracking).to have_received(:track_exception)
          .with(an_instance_of(ActiveRecord::StatementInvalid), project_id: project.id,
            import_sync_repository_id: repository.id).twice
      end
    end

    context 'when the import does not enable continuous sync' do
      let(:continuous_sync) { false }

      it 'writes no mapping' do
        expect { importer.execute }.to change { Upload.count }.by(2)
        expect(Import::Sync::AttachmentUpload.count).to eq(0)
      end
    end

    context 'when the repository is no longer provisioning' do
      before do
        repository.update!(authority_state: :provider_canonical)
      end

      it 'writes no mapping' do
        expect { importer.execute }.to change { Upload.count }.by(2)
        expect(Import::Sync::AttachmentUpload.count).to eq(0)
      end
    end
  end

  context 'without a sync repository' do
    it 'imports the attachments and writes no mapping' do
      expect { importer.execute }.to change { Upload.count }.by(2)
      expect(Import::Sync::AttachmentUpload.count).to eq(0)
      expect(record.reload.description).not_to include('github.com')
    end
  end
end
