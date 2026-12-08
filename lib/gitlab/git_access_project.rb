# frozen_string_literal: true

module Gitlab
  class GitAccessProject < GitAccess
    extend ::Gitlab::Utils::Override

    CreationError = Class.new(StandardError)

    ERROR_MESSAGES = {
      namespace_not_found: 'The namespace you were looking for could not be found.'
    }.freeze

    override :download_ability
    def download_ability
      :download_code
    end

    override :push_ability
    def push_ability
      :push_code
    end

    # @note The caller must create the repository during git-receive-pack, once the
    #   client's object format is known. Only meaningful after {#check}.
    override :pending_repository_creation?
    def pending_repository_creation?
      !!@repository_awaiting_creation && defer_repository_creation?
    end

    # @note Nobody will create the repository later when deferral is off, so create it
    #   here, once every check has passed.
    override :check
    def check(cmd, changes)
      super.tap { create_repository_now! if @repository_awaiting_creation && !defer_repository_creation? }
    end

    private

    override :check_repository_existence!
    def check_repository_existence!
      # repository_awaiting_creation? goes first: its repository.exists? call is
      # shared with super, so pushes to existing repositories pay nothing extra.
      @repository_awaiting_creation = repository_awaiting_creation?

      super unless @repository_awaiting_creation
    end

    override :check_container!
    def check_container!
      check_namespace!
      ensure_project_on_push!

      super
    end

    def check_namespace!
      raise NotFoundError, ERROR_MESSAGES[:namespace_not_found] unless namespace_path.present?
    end

    # @note Evaluated once per check, so a flag flipping mid-request cannot leave a
    #   project created without a repository that nobody then creates.
    def defer_repository_creation?
      strong_memoize(:defer_repository_creation) do
        next false unless supports_pending_repository_creation

        Feature.enabled?(:deferred_repository_creation_for_push, deferral_flag_actor) &&
          Feature.enabled?(:support_sha256_repositories, user)
      end
    end

    # @note True for a push-to-create project that has no repository yet, including
    #   one whose first push never reached git-receive-pack.
    def repository_awaiting_creation?
      return false unless project && receive_pack?
      return false if repository.exists?
      return false if project.project_repository.present?
      return false if owned_by_another_flow?

      # Only whoever push-created the project may finish it, so pushing grants
      # nobody a repository they could not have created before.
      push_to_create_allowed?(project.namespace, project) && project.creator_id == user.id
    end

    def push_to_create_allowed?(target_namespace, existing_project = nil)
      return false if deploy_key?
      return false unless changes == ANY && authentication_abilities.include?(:push_code)
      # An existing project already counts towards the personal project limit
      return true if existing_project && can_create_repository_in_ui?(existing_project)

      Ability.allowed?(user, :create_projects, target_namespace)
    end

    def can_create_repository_in_ui?(existing_project)
      Ability.allowed?(user, :create_project_repository, existing_project)
    end

    # @note import? covers imports and forks; import_state covers imports whose type was cleared.
    def owned_by_another_flow?
      project.pending_delete? || project.import? || project.import_state.present?
    end

    def create_repository_now!
      if project.create_repository(default_branch: project.default_branch_or_main)
        # Record it as CreateService would, so post-receive does not publish the created event again
        project.track_project_repository
        return
      end

      # Workhorse may have created it for a concurrent push
      return if repository.raw_repository.exists?

      raise CreationError, 'Failed to create repository'
    end

    # @note The root namespace exists before push-to-create creates the project, so
    #   every push to the project gets the same flag state.
    def deferral_flag_actor
      project ? project.root_namespace : namespace.root_ancestor
    end

    def namespace
      strong_memoize(:namespace) { Namespace.find_by_full_path(namespace_path) }
    end

    def namespace_path
      strong_memoize(:namespace_path) { repository_path_match[:namespace_path] }
    end

    def project_path
      strong_memoize(:project_path) { repository_path_match[:project_path] }
    end

    def repository_path_match
      strong_memoize(:repository_path_match) { repository_path&.match(Gitlab::PathRegex.full_project_git_path_regex) || {} }
    end

    def ensure_project_on_push!
      return if project
      return unless receive_pack? && push_to_create_allowed?(namespace)

      enforce_organization_maintenance!(namespace.organization)

      project_params = {
        path: project_path,
        namespace_id: namespace.id,
        organization_id: namespace.organization_id,
        visibility_level: Gitlab::VisibilityLevel::PRIVATE,
        skip_repository: defer_repository_creation?
      }

      project = Projects::CreateService.new(user, project_params).execute

      raise CreationError, "Could not create project: #{project.errors.full_messages.join(', ')}" unless project.saved?

      self.container = project
      user_access.container = project

      Checks::ProjectCreated.new(repository, user, protocol).add_message
    end
  end
end

Gitlab::GitAccessProject.prepend_mod_with('Gitlab::GitAccessProject')
