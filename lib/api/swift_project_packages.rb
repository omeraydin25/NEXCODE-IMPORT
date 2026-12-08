# frozen_string_literal: true

###
# API endpoints for the Swift package registry
#
# Implements the Swift Package Registry specification, project scoped:
# https://github.com/swiftlang/swift-package-manager/blob/main/Documentation/PackageRegistry/Registry.md
module API
  class SwiftProjectPackages < ::API::Base
    include ::API::Helpers::Authentication

    helpers ::API::Helpers::PackagesHelpers
    helpers ::API::Helpers::Packages::Swift::ApiErrorFormatter

    feature_category :package_registry
    urgency :low

    # The specification numbers the API itself, separately from GitLab's /api/v4.
    # Sent on every response the route and `render_structured_api_error!` produce (section 3.5).
    CONTENT_VERSION = ::API::Helpers::Packages::Swift::ApiErrorFormatter::CONTENT_VERSION

    PACKAGE_REQUIREMENTS = {
      package_scope: ::API::NO_SLASH_URL_PART_REGEX,
      package_name: ::API::NO_SLASH_URL_PART_REGEX
    }.freeze

    authenticate_with do |accept|
      accept.token_types(:personal_access_token_with_username, :deploy_token_with_username, :job_token_with_username)
            .sent_through(:http_basic_auth)
      accept.token_types(:personal_access_token, :deploy_token, :job_token)
            .sent_through(:http_bearer_token)
    end

    helpers do
      def project
        user_project(action: :read_package)
      end

      def swift_problem!(detail, status)
        render_api_error!(detail, status)
      end

      def swift_not_found!(detail)
        swift_problem!(detail, 404)
      end

      def swift_package_name
        # Sections 4.1 and 4.2: a client may append `.json` to ask for JSON explicitly. A package
        # name cannot contain a dot, so the suffix is unambiguous and is stripped before
        # anything reads the name.
        params[:package_name].delete_suffix('.json')
      end

      def validate_swift_identifier!
        return if params[:package_scope].match?(::Gitlab::Regex.swift_package_scope_regex) &&
          swift_package_name.match?(::Gitlab::Regex.swift_package_name_regex)

        swift_problem!('invalid package identifier', 400)
      end
    end

    params do
      requires :id, types: [String, Integer], desc: 'ID or URL-encoded path of the project.'
    end

    resource :projects, requirements: ::API::NAMESPACE_OR_PROJECT_REQUIREMENTS do
      after_validation do
        require_packages_enabled!

        not_found! unless ::Feature.enabled?(:package_registry_swift_support, project)

        header 'Content-Version', CONTENT_VERSION
      end

      namespace ':id/packages/swift' do
        desc 'List all releases for a Swift package' do
          detail 'Lists all releases available for a package identifier, highest version first.'
          success code: 200
          failure [
            { code: 400, message: 'Bad Request' },
            { code: 401, message: 'Unauthorized' },
            { code: 403, message: 'Forbidden' },
            { code: 404, message: 'Not Found' }
          ]
          produces %w[application/json]
          tags %w[packages_swift]
        end
        params do
          requires :package_scope, type: String, desc: 'Scope of the Swift package.'
          requires :package_name, type: String, desc: 'Name of the Swift package.'
        end
        route_setting :authentication, authenticate_non_public: true
        route_setting :authorization, permissions: :read_swift_package, boundary_type: :project,
          job_token_policies: :read_packages, allow_public_access_for_enabled_project_features: :package_registry
        get ':package_scope/:package_name', requirements: PACKAGE_REQUIREMENTS do
          authorize_read_package!(project)

          validate_swift_identifier!

          # The package finder is wired in by a later merge request
          # (https://gitlab.com/gitlab-org/gitlab/-/issues/12233); until then the endpoint
          # authenticates and validates the identifier but reports every package as missing.
          swift_not_found!('package not found')
        end
      end
    end
  end
end
