# frozen_string_literal: true

module Repositories
  # Stores the uuid gitway assigned a repository on the row Rails tracks it with. gitway names a
  # repository the way Gitaly does, by storage and relative path, so the kind of repository comes
  # from the path, read back the way Rails builds those paths.
  #
  # A uuid is set once and never changes, so the same uuid again is a success and a different one
  # is refused rather than overwritten.
  class SetUuidService
    # An unset Go uuid.UUID marshals to the nil UUID. Since a stored uuid is never overwritten,
    # accepting it once would pin the repository to it for good.
    NIL_UUID = '00000000-0000-0000-0000-000000000000'

    def initialize(storage:, relative_path:, uuid:)
      @storage = storage
      # Rails stores disk_path without .git.
      @disk_path = relative_path.delete_suffix('.git')
      # Postgres reads a uuid column back in lower case, so compare in that form.
      @uuid = uuid.to_s.downcase
    end

    def execute
      return invalid_uuid unless ::Gitlab::UUID.uuid?(uuid) && uuid != NIL_UUID

      # gitway can report a repository moments after its row is created, before a replica has it.
      ::Gitlab::Database::LoadBalancing::SessionMap.current(::ApplicationRecord.load_balancer).use_primary do
        record = find_record
        next not_found unless record

        store(record)
      end
    end

    private

    attr_reader :storage, :disk_path, :uuid

    def store(record)
      return result_for(record.repository_uuid) if record.repository_uuid

      # Checked first because a unique violation would abort a transaction the caller is in. Across
      # tables it is the only guard, and not atomic: only a gitway bug handing one uuid to two
      # repositories at once could slip past it.
      if uuid_models.any? { |model| model.repository_uuid_taken?(uuid) }
        # Another report of this uuid may have stored it on this row since the row was loaded.
        stored_uuid = record.stored_repository_uuid
        return stored_uuid ? result_for(stored_uuid) : uuid_taken
      end

      stored_uuid = record.fill_repository_uuid(uuid)
      # The row was deleted after find_record.
      return not_found unless stored_uuid

      result_for(stored_uuid)
    rescue ActiveRecord::RecordNotUnique
      # Another row on this table took the uuid between the check and the update.
      uuid_taken
    end

    def result_for(stored_uuid)
      stored_uuid == uuid ? ServiceResponse.success : uuid_mismatch(stored_uuid)
    end

    def find_record
      if disk_path.start_with?("#{Storage::Hashed::POOL_PATH_PREFIX}/")
        PoolRepository.find_by_storage_and_disk_path(storage, disk_path)
      elsif disk_path.start_with?("#{Storage::Hashed::SNIPPET_REPOSITORY_PATH_PREFIX}/")
        SnippetRepository.find_by_storage_and_disk_path(storage, disk_path)
      else
        find_project_record
      end
    end

    # @return [ApplicationRecord, nil]
    # @note A project's own path is tried first: on legacy storage a project can be named like
    #   another project's wiki or design repository.
    def find_project_record
      project_repository = find_project_repository(disk_path)
      return project_repository if project_repository

      if disk_path.end_with?(Gitlab::GlRepository::WIKI.path_suffix)
        project_for(disk_path.delete_suffix(Gitlab::GlRepository::WIKI.path_suffix))&.wiki_repository
      elsif disk_path.end_with?(Gitlab::GlRepository::DESIGN.path_suffix)
        project_for(disk_path.delete_suffix(Gitlab::GlRepository::DESIGN.path_suffix))&.design_management_repository
      end
    end

    def find_project_repository(path)
      ProjectRepository.find_by_storage_and_disk_path(storage, path)
    end

    # @return [Project, nil] the project whose repository is at the path on this storage
    def project_for(project_disk_path)
      find_project_repository(project_disk_path)&.project
    end

    def uuid_models
      [ProjectRepository, Projects::WikiRepository, DesignManagement::Repository, SnippetRepository, PoolRepository]
    end

    def invalid_uuid
      ServiceResponse.error(message: 'uuid must be a valid, non-nil uuid', reason: :invalid_uuid)
    end

    def not_found
      ServiceResponse.error(message: 'Repository not found', reason: :not_found)
    end

    # @param stored [String]
    # @return [ServiceResponse]
    # @note The stored uuid goes back to gitway, so it can tell its own record is out of date.
    def uuid_mismatch(stored)
      ServiceResponse.error(message: 'The repository already has a different uuid', reason: :uuid_mismatch,
        payload: { repository_uuid: stored })
    end

    def uuid_taken
      ServiceResponse.error(message: 'The uuid belongs to another repository', reason: :uuid_taken)
    end
  end
end

Repositories::SetUuidService.prepend_mod
