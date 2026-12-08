# frozen_string_literal: true

module Repositories
  # `/o/<org>/<path>.git` is ambiguous: it is the canonical URL of a container
  # whose own route path carries the organization prefix, and it is also the
  # legacy organization-scoped URL of `<path>.git`. Unlike group, project and
  # user routes, the Git routes have no container lookup of their own, so
  # resolve it here. A path that names no container and no namespace does not
  # match, which lets the legacy form fall through to
  # `redirect_organization_scoped`.
  class OrganizationScopedUrlConstraint
    ORGANIZATION_SCOPE_PREFIX = "#{Gitlab::PathRegex::ORGANIZATION_ROUTE_SCOPE}/".freeze

    def matches?(request)
      return true unless organization_scoped?(request)

      path = repository_path(request)

      # Not `present?`: a wiki without pages responds to `empty?`, so `blank?`
      # reports it as absent.
      container, = Gitlab::RepoPath.parse(path)

      !container.nil? || namespace_exists?(path)
    end

    # @note Gitlab::RackAttack::LabkitRateLimit::EndpointResolver walks the
    #   routes before anything is served and must not query.
    # @return [true, nil] nil when only a lookup could tell
    def matches_without_database?(request)
      true unless organization_scoped?(request)
    end

    private

    def organization_scoped?(request)
      repository_path(request).start_with?(ORGANIZATION_SCOPE_PREFIX)
    end

    # @note A push can create a missing project, so an existing namespace is
    #   enough. Gitlab::GitAccessProject derives it from the same regex.
    def namespace_exists?(path)
      git_path = "#{path.delete_suffix('.git')}.git"
      namespace_path = Gitlab::PathRegex.full_project_git_path_regex.match(git_path)&.[](:namespace_path)

      namespace_path.present? && Namespace.find_by_full_path(namespace_path).present?
    end

    def repository_path(request)
      request.params[:repository_path].to_s
    end
  end
end
