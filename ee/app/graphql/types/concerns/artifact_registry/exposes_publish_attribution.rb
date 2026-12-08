# frozen_string_literal: true

module ArtifactRegistry
  # Resolves the publish-attribution references Artifact Registry stores on a version or a
  # manifest into GitLab records.
  module ExposesPublishAttribution
    extend ActiveSupport::Concern

    COMMIT_ROUTE_SHA = /\A#{::Gitlab::Git::Commit::RAW_SHA_PATTERN}\z/

    PROJECT_PRELOADS = [:route, :project_feature, { namespace: [:route] }].freeze

    class_methods do
      # @param noun [String] element name the field descriptions use
      # @param milestone [String] milestone the fields are introduced in
      def exposes_publish_attribution(noun:, milestone:)
        field :created_by, ::Types::UserType,
          null: true,
          experiment: { milestone: milestone },
          description: "User who published the #{noun}, resolved from the reference Artifact " \
            'Registry stores. Null when it stored none or the user no longer exists.'

        field :project, ::Types::ProjectType,
          null: true,
          experiment: { milestone: milestone },
          description: "Project the #{noun} was published from, resolved from the reference " \
            'Artifact Registry stores. Null when it stored none, the project no longer exists, ' \
            'or the viewer cannot see the project.'

        field :commit_sha, GraphQL::Types::String,
          null: true,
          experiment: { milestone: milestone },
          description: "Commit SHA the #{noun} was published from, within the resolved project. " \
            'Null when there is no SHA or project, or the viewer cannot read the project code.'

        field :commit_path, GraphQL::Types::String,
          null: true,
          experiment: { milestone: milestone },
          description: 'Web path to the publishing commit within the resolved project. Null ' \
            'when there is no SHA or project, or the viewer cannot read the project code.'

        field :job, ::Types::Ci::JobType,
          null: true,
          experiment: { milestone: '19.7' },
          description: "CI/CD job that published the #{noun}, resolved from the reference " \
            'Artifact Registry stores. Null when it stored none, the job no longer exists, ' \
            '`project` is null, the job is not in `project`, or the viewer cannot read the job.'
      end
    end

    # @return [User, nil] lazily, the publisher Artifact Registry stored
    def created_by
      return unless object.created_by

      ::Gitlab::Graphql::Loaders::BatchModelLoader.new(::User, object.created_by).find
    end

    # @return [Project, nil] lazily, the stored project, loaded with the page's other projects
    def project
      return unless object.project_id

      ::BatchLoader::GraphQL.for(object.project_id.to_i)
        .batch(key: [:artifact_registry_attribution_projects, current_user]) do |project_ids, loader|
        load_projects(project_ids).each { |project| loader.call(project.id, project) }
      end
    end

    # @return [String, nil] lazily, the stored SHA when the viewer can read the project code
    # @note Both commit fields need read_code, not just read_project: they expose repository data.
    def commit_sha
      ::Gitlab::Graphql::Lazy.with_value(authorized_commit_project) do |commit_project|
        object.git_commit_sha if commit_project
      end
    end

    # @return [String, nil] lazily, the commit web path when the viewer can read the project code
    def commit_path
      ::Gitlab::Graphql::Lazy.with_value(authorized_commit_project) do |commit_project|
        ::Gitlab::Routing.url_helpers.project_commit_path(commit_project, object.git_commit_sha) if commit_project
      end
    end

    # @return [Ci::Build, nil] lazily, the stored job when it is in the visible project and readable
    # @note CiJob declares no authorize ability, only a granular token check, so this must check read_build.
    def job
      return unless object.job_id && object.project_id

      lazy_build = ::Gitlab::Graphql::Loaders::BatchModelLoader.new(::Ci::Build, object.job_id).find

      ::Gitlab::Graphql::Lazy.with_value(visible_project) do |job_project|
        next unless job_project

        ::Gitlab::Graphql::Lazy.with_value(lazy_build) do |build|
          next unless build && build.project_id == job_project.id

          # The batched project carries the preloaded access data read_build and the job paths use.
          build.association(:project).target = job_project
          build if ::Ability.allowed?(current_user, :read_build, build)
        end
      end
    end

    private

    # @return [Project, nil] lazily, the project when the viewer can see it
    def visible_project
      ::Gitlab::Graphql::Lazy.with_value(project) do |resolved_project|
        resolved_project if resolved_project && ::Types::ProjectType.authorized?(resolved_project, context)
      end
    end

    # @param project_ids [Array<Integer>] IDs referenced on the page
    # @return [Array<Project>] the projects, with the viewer's access checks preloaded
    def load_projects(project_ids)
      projects = ::Project.id_in(project_ids).to_a
      ActiveRecord::Associations::Preloader.new(records: projects, associations: PROJECT_PRELOADS).call
      ::Preloaders::ProjectPolicyPreloader.new(projects, current_user).execute
      ::Gitlab::Graphql::Authz::BoundaryExtractors::Preloader
        .preload_boundaries(::Types::ProjectType, projects, context)

      projects
    end

    # @return [Project, nil] lazily, the project when the viewer can read its code
    # @note The is_a?(String) guard stops a non-string that stringifies to hex from reaching the route.
    def authorized_commit_project
      sha = object.git_commit_sha
      return unless sha.is_a?(String) && sha.match?(COMMIT_ROUTE_SHA) && object.project_id

      ::Gitlab::Graphql::Lazy.with_value(visible_project) do |commit_project|
        commit_project if commit_project && ::Ability.allowed?(current_user, :read_code, commit_project)
      end
    end
  end
end
