# frozen_string_literal: true

module Geo
  # This service is intended to remove any repository, including its
  # registry record when container object doesn't exist anymore.
  class RepositoryRegistryRemovalService
    include ::Gitlab::Geo::LogHelpers

    attr_reader :params, :replicator, :id, :name, :full_path

    # @replicator [Gitlab::Geo::Replicator] Gitlab Geo Replicator
    # @params [Hash] Should include keys: full_path, repository_storage, disk_path
    def initialize(replicator, params = {})
      @replicator = replicator
      @params = params
      @full_path = params[:full_path]
      @id = replicator.model_record_id
    end

    def execute
      destroy_repository
      destroy_registry if registry
    end

    private

    def destroy_repository
      return destroy_derived_repositories unless full_path

      destroy_repository_at(params[:disk_path], params[:repository_storage], params)
    end

    # The delete event data is missing, and the shard is unknown, so try the derived
    # paths on every shard. IDs are never reused, so a match belongs to the deleted container.
    def destroy_derived_repositories
      return unless remove_derived_repositories?

      replicator.derived_disk_paths.each do |disk_path|
        Gitlab.config.repositories.storages.each_key do |shard|
          destroy_derived_repository(disk_path, shard)
        end
      end
    end

    # One unreachable shard must not block the registry removal; the log keeps the location of anything left behind.
    def destroy_derived_repository(disk_path, shard)
      return unless Gitlab::Git::Repository.new(shard, "#{disk_path}.git", nil, nil).exists?

      destroy_repository_at(disk_path, shard, { disk_path: disk_path, repository_storage: shard })
    rescue GRPC::BadStatus, Gitlab::Git::BaseError => e
      log_error("#{replicator.replicable_name} couldn't be destroyed", e,
        { disk_path: disk_path, repository_storage: shard })
    end

    def remove_derived_repositories?
      return false unless ::Gitlab::Geo.secondary?
      return false unless ::Feature.enabled?(:geo_repository_removal_uses_derived_location, :instance)

      # A model that still exists (e.g. left selective sync) is out of scope here.
      !replicator.class.model.primary_key_in(id).exists?
    end

    def destroy_repository_at(disk_path, shard, log_params)
      repository = Repository.new(disk_path, self, shard: shard)
      result = ::Repositories::DestroyService.new(repository).execute

      if result[:status] == :success
        log_info('Repository removed', log_params)
      else
        log_error("#{replicator.replicable_name} couldn't be destroyed", nil, log_params)
      end
    end

    def destroy_registry
      registry.destroy

      log_info('Registry removed', params)
    end

    def registry
      replicator.registry
    end
  end
end
