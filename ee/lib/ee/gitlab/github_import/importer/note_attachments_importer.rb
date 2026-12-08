# frozen_string_literal: true

module EE
  module Gitlab
    module GithubImport
      module Importer
        module NoteAttachmentsImporter
          extend ::Gitlab::Utils::Override
          include ProvisioningSyncRepository

          private

          # @note Only while continuous sync is provisioning, so sync passes can reuse each download.
          override :record_upload
          def record_upload(attachment, uploader)
            repository = provisioning_sync_repository
            return super unless repository

            ::Import::Sync::AttachmentUpload.record(
              repository: repository, url: attachment.url, upload: uploader.upload
            )
          end
        end
      end
    end
  end
end
