# frozen_string_literal: true

module Shardable
  extend ActiveSupport::Concern

  included do
    belongs_to :shard

    scope :for_repository_storage, ->(repository_storage) { joins(:shard).where(shards: { name: repository_storage }) }
    scope :for_shard, ->(shard) { where(shard_id: shard) }

    # @param repository_storage [String]
    # @param disk_path [String]
    # @return [ApplicationRecord, nil]
    # @note Every shardable table stores the repository's disk_path beside its shard.
    def self.find_by_storage_and_disk_path(repository_storage, disk_path)
      for_repository_storage(repository_storage).find_by(disk_path: disk_path)
    end

    validates :shard, presence: true
  end

  def shard_name
    shard&.name
  end

  def shard_name=(name)
    self.shard = Shard.by_name(name)
  end
end
