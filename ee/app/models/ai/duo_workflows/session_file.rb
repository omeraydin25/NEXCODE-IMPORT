# frozen_string_literal: true

module Ai
  module DuoWorkflows
    class SessionFile < ::ApplicationRecord
      include FileStoreMounter

      MAX_SIZE = 2.megabytes
      MAX_FILENAME_LENGTH = 255
      ALLOWED_CONTENT_TYPES = %w[image/png image/jpeg image/webp].freeze
      MAX_FILES_PER_USER = 1000

      self.table_name = :duo_workflows_session_files

      attribute :file_store, :integer, default: -> { SessionFileUploader.default_store }

      mount_file_store_uploader SessionFileUploader

      belongs_to :workflow, class_name: 'Ai::DuoWorkflows::Workflow', optional: true
      belongs_to :project, optional: true
      belongs_to :namespace, optional: true

      populate_sharding_key :project_id, source: :workflow
      populate_sharding_key :namespace_id, source: :workflow

      # The workflow_id FK nullifies on delete, so both Rails and SQL deletes leave orphans for the cleanup worker.
      scope :orphaned, -> { where(workflow_id: nil) }
      scope :for_archived_workflows, -> { joins(:workflow).merge(Workflow.archived) }

      validates :size, presence: true, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: MAX_SIZE }
      validates :file, presence: true
      validate :filename_length
      # Direct upload skips the uploader's `before :cache` hooks, so the type is checked here instead.
      validates :content_type, presence: true, length: { maximum: 255 }, inclusion: { in: ALLOWED_CONTENT_TYPES }
      validate :user_below_file_count_limit, on: :create

      def self.id_and_filename_pairs(ids)
        id_in(ids).limit(ids.size).pluck(:id, :file)
      end

      private

      def user_below_file_count_limit
        return unless workflow

        files_of_user = self.class.joins(:workflow).where(workflow: { user_id: workflow.user_id })
        return if files_of_user.limit(MAX_FILES_PER_USER).count < MAX_FILES_PER_USER

        errors.add(:base, :file_count_limit_reached,
          message: format(_('User has reached the limit of %{count} files'), count: MAX_FILES_PER_USER))
      end

      # Bytes, not chars: a local cache path is limited to 255 bytes, which also satisfies the char constraint.
      def filename_length
        return if file.filename.to_s.bytesize <= MAX_FILENAME_LENGTH

        errors.add(:file, format(_('name is too long (maximum is %{count} bytes)'), count: MAX_FILENAME_LENGTH))
      end
    end
  end
end
