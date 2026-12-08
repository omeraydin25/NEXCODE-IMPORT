# frozen_string_literal: true

module Authn
  module TokenExchange
    module AuthorizationDetails
      # The authorization_details claim of a gitlab-repositories token.
      module Repository
        # @param project [Project]
        # @param actions [Array<String>]
        # @return [Hash, nil] nil until the repository has a repository_uuid, which the endpoint refuses
        # @note The repository_uuid gitway assigns picks the repository. gl_project_path, the project's
        #   full path, which Rails also sends Gitaly as the project repository's gl_project_path, only lets
        #   gitway refuse a clone URL that names another repository. The entry never carries a project ID,
        #   storage or disk path.
        def self.build(project, actions)
          repository_uuid = project.project_repository&.repository_uuid
          return unless repository_uuid

          {
            type: 'gitlab_repository',
            actions: actions,
            repository_uuid: repository_uuid,
            gl_project_path: project.full_path
          }
        end
      end
    end
  end
end
