# frozen_string_literal: true

FactoryBot.define do
  factory :import_sync_attachment_upload, class: 'Import::Sync::AttachmentUpload' do
    repository { association(:import_sync_repository) }
    project_id { repository.project_id }
    sequence(:url_digest) { |n| Digest::SHA256.hexdigest("https://github.com/user-attachments/assets/#{n}") }
    upload { association(:upload, :issuable_upload, model: repository.project) }
  end
end
