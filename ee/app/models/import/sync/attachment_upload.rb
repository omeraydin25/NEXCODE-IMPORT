# frozen_string_literal: true

module Import
  module Sync
    # Maps a GitHub attachment URL to the GitLab upload created for it, so sync passes
    # reuse the upload instead of downloading the attachment again.
    class AttachmentUpload < ApplicationRecord
      include ShaAttribute

      self.table_name = 'import_sync_attachment_uploads'

      sha_attribute :url_digest

      belongs_to :repository,
        class_name: 'Import::Sync::Repository',
        foreign_key: :import_sync_repository_id,
        inverse_of: false,
        optional: false
      belongs_to :upload, optional: false

      populate_sharding_key :project_id, source: :repository

      scope :for_project, ->(project_id) { where(project_id: project_id) }

      validates :project_id, presence: true
      validates :url_digest, presence: true

      # @note Signed URLs change their query string on every fetch and fragments never
      #   change the file, so neither is part of the attachment's identity.
      def self.url_digest(url)
        uri = URI.parse(url)
        uri.query = uri.fragment = nil
        uri.host = uri.host&.downcase
        OpenSSL::Digest::SHA256.hexdigest(uri.to_s)
      rescue URI::InvalidURIError
        OpenSSL::Digest::SHA256.hexdigest(url)
      end

      # @return [Hash{String => Integer}] upload IDs by URL digest, fetched in one query
      def self.upload_ids_by_digest(repository:, urls:)
        where(import_sync_repository_id: repository.id, url_digest: urls.map { |url| url_digest(url) }.uniq)
          .select(:url_digest, :upload_id)
          .to_h { |mapping| [mapping.url_digest, mapping.upload_id] }
      end

      # @note Replaces a mapping whose upload was not reusable. A failed write is tracked, not raised:
      #   the mapping only caches a download, so the import must still link the upload it created.
      #   Timeouts and connection errors are rescued on purpose too: a retry would upload the file again.
      def self.record(repository:, url:, upload:)
        upsert(
          {
            project_id: repository.project_id,
            import_sync_repository_id: repository.id,
            url_digest: url_digest(url),
            upload_id: upload.id
          },
          unique_by: [:import_sync_repository_id, :url_digest],
          update_only: [:upload_id]
        )
      rescue ActiveRecord::ActiveRecordError => error
        ::Gitlab::ErrorTracking.track_exception(error, project_id: repository.project_id,
          import_sync_repository_id: repository.id)
        nil
      end
    end
  end
end
