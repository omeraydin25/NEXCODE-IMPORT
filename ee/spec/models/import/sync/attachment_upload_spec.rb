# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Import::Sync::AttachmentUpload, feature_category: :importers do
  let(:repository) { create(:import_sync_repository) }
  let(:url) { 'https://github.com/user-attachments/assets/2d4b9a41-6f3c-4c1e-9b8e-0b7f1e6a3c11' }

  describe 'associations' do
    subject(:mapping) { build(:import_sync_attachment_upload, repository: build(:import_sync_repository)) }

    it { is_expected.to belong_to(:repository).class_name('Import::Sync::Repository').required }
    it { is_expected.to belong_to(:upload).required }
  end

  describe 'sharding key' do
    subject(:mapping) { build(:import_sync_attachment_upload, repository: repository, project_id: nil) }

    it { is_expected.to populate_sharding_key(:project_id).with(repository.project_id) }
  end

  describe 'validations' do
    subject(:mapping) { build(:import_sync_attachment_upload, repository: repository) }

    it { is_expected.to validate_presence_of(:url_digest) }
  end

  describe '.url_digest' do
    it 'returns the SHA256 hex digest of the URL' do
      expect(described_class.url_digest(url)).to eq(OpenSSL::Digest::SHA256.hexdigest(url))
    end

    it 'ignores the query string, the fragment, and the host case' do
      expect(described_class.url_digest('https://Private-User-Images.githubusercontent.com/1/a.png?jwt=abc#x'))
        .to eq(described_class.url_digest('https://private-user-images.githubusercontent.com/1/a.png'))
    end

    it 'keeps the path case' do
      expect(described_class.url_digest('https://github.com/files/1/A.pdf'))
        .not_to eq(described_class.url_digest('https://github.com/files/1/a.pdf'))
    end

    it 'digests a URL without a host' do
      expect(described_class.url_digest('/octo/repo/files/1/a.pdf?x=1'))
        .to eq(OpenSSL::Digest::SHA256.hexdigest('/octo/repo/files/1/a.pdf'))
    end

    it 'digests a URL that cannot be parsed as is' do
      url = 'https://github.com/a b'

      expect(described_class.url_digest(url)).to eq(OpenSSL::Digest::SHA256.hexdigest(url))
    end
  end

  describe '.record and .upload_ids_by_digest' do
    let(:digest) { described_class.url_digest(url) }
    let(:upload) { create(:upload, :issuable_upload, model: repository.project) }
    let(:other_upload) { create(:upload, :issuable_upload, model: repository.project) }

    it 'records a mapping and finds it by URL' do
      described_class.record(repository: repository, url: url, upload: upload)

      expect(described_class.last).to have_attributes(
        project_id: repository.project_id, import_sync_repository_id: repository.id, upload_id: upload.id
      )
      expect(described_class.upload_ids_by_digest(repository: repository, urls: [url, "#{url}?jwt=a", "#{url}2"]))
        .to eq(digest => upload.id)
    end

    it 'points an existing mapping at the new upload' do
      described_class.record(repository: repository, url: url, upload: upload)

      expect { described_class.record(repository: repository, url: "#{url}?jwt=new", upload: other_upload) }
        .not_to change { described_class.count }
      expect(described_class.upload_ids_by_digest(repository: repository, urls: [url])).to eq(digest => other_upload.id)
    end

    it 'does not find a mapping of another repository' do
      described_class.record(repository: create(:import_sync_repository), url: url, upload: upload)

      expect(described_class.upload_ids_by_digest(repository: repository, urls: [url])).to be_empty
    end

    it 'is removed with its upload' do
      described_class.record(repository: repository, url: url, upload: upload)

      expect { upload.destroy! }.to change { described_class.count }.by(-1)
    end
  end
end
