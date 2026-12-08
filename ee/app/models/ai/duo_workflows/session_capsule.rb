# frozen_string_literal: true

module Ai
  module DuoWorkflows
    class SessionCapsule < ::ApplicationRecord
      include FileStoreMounter

      self.table_name = 'duo_workflows_session_capsules'

      # Counted from the capsule's creation, so a capsule can outlive the session's checkpoints, which
      # are kept for 30 days from the session's creation.
      RETENTION_PERIOD = 30.days
      MAX_FILE_SIZE = 100.megabytes

      # Required only on create: after the session is deleted, both can point at nothing while the
      # row is pending_destruction and waits for a cleanup worker.
      belongs_to :workflow, class_name: 'Ai::DuoWorkflows::Workflow', optional: true
      belongs_to :namespace, optional: true

      enum :status, { active: 0, pending_destruction: 1 }

      attribute :file_store, default: -> { SessionCapsuleUploader.default_store }
      mount_file_store_uploader SessionCapsuleUploader

      populate_sharding_key(:namespace_id) { workflow&.namespace_id || workflow&.project&.project_namespace_id }

      before_validation :set_expire_at, on: :create

      validates :workflow, :namespace, presence: true, on: :create
      validates :file, presence: true
      validates :thread_ts, length: { maximum: 255 }
      validates :size, presence: true,
        numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: MAX_FILE_SIZE }

      scope :expired, -> { where(expire_at: ...Time.current) }
      scope :not_expired, -> { where(expire_at: Time.current..) }
      scope :order_by_created_at_desc, -> { order(created_at: :desc, id: :desc) }
      scope :order_by_id_asc, -> { order(id: :asc) }
      scope :for_thread_ts, ->(thread_ts) { where(thread_ts: thread_ts) }

      def self.mark_expired_for_destruction(limit:)
        active.expired.limit(limit).update_all(status: statuses[:pending_destruction], updated_at: Time.current)
      end

      private

      def set_expire_at
        self.expire_at ||= RETENTION_PERIOD.from_now
      end
    end
  end
end
