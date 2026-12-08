# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registered in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  class SnapshotYear < ApplicationRecord
    enum :purl_type, ::Enums::Sbom.purl_types
    enum :data_type, ::Enums::PackageMetadata.data_types
    enum :state, { pending: 0, loading: 1, done: 2, missing: 3, replaying: 4 }

    validates :purl_type, :data_type, :state, presence: true
    validates :year, presence: true, numericality: { only_integer: true, in: 2000..9999 }
    validates :chunk, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
    validates :snapshot_until, numericality: { only_integer: true }, allow_nil: true
    validates :shard_count, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true

    scope :for_registry, ->(data_type, purl_type) { where(data_type: data_type, purl_type: purl_type) }
    scope :due, -> { pending.or(loading).or(missing.where(next_retry_at: ..Time.current)) }
  end
end
