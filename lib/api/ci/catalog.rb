# frozen_string_literal: true

module API
  module Ci
    class Catalog < ::API::Base
      feature_category :pipeline_composition

      params do
        requires :id, types: [String, Integer], desc: 'ID or URL-encoded path of the project.'
      end
      resource :projects, requirements: ::API::NAMESPACE_OR_PROJECT_REQUIREMENTS do
        desc 'Publish a new component project release as version to the CI/CD catalog' do
          detail 'Publishes a release of a catalog resource as version to the CI/CD catalog.'
          named 'publish_version'
          success Entities::Ci::Catalog::Resources::Version
          failure [
            { code: 401, message: 'Unauthorized' },
            { code: 403, message: 'Forbidden' },
            { code: 404, message: 'Not found' },
            { code: 422, message: 'Unprocessable entity' }
          ]
          tags ['ci_catalog']
        end
        params do
          requires :version, type: String, desc: 'The version of the catalog resource / tag of the release to publish'
          requires :metadata, type: Hash, desc: 'Metadata for the release.'
        end
        route_setting :authentication, job_token_allowed: true
        route_setting :authorization, job_token_policies: :admin_releases, permissions: :publish_catalog_version,
          boundary_type: :project
        # Note: This endpoint should only be used by CLI tools and should be authenticated with a job token.
        # For this reason, we should not document the endpoint in the API docs.
        post ':id/catalog/publish' do
          release = user_project.releases.find_by_tag!(params[:version])
          authorize! :publish_catalog_version, release

          # While this flag is disabled, `Releases::CreateService` already publishes the release,
          # so we accept the CLI's publish request as a no-op instead of failing.
          if Feature.disabled?(:ci_release_cli_catalog_publish_option, user_project) &&
              release.catalog_resource_version
            present release.catalog_resource_version, with: Entities::Ci::Catalog::Resources::Version
          else
            result = ::Ci::Catalog::Resources::ReleaseService.new(release, current_user, params[:metadata]).execute

            if result.success?
              present result.payload[:version], with: Entities::Ci::Catalog::Resources::Version
            else
              render_api_error!(result.message, 422)
            end
          end
        end
      end

      namespace 'ci/catalog/bundled_components' do
        desc 'List bundled CI/CD catalog components' do
          detail 'Lists the bundled components of GitLab-maintained catalog resources, so that customer cells ' \
            'can sync them. Uses keyset pagination.'
          is_array true
          success Entities::Ci::Catalog::BundledComponent
          failure [
            { code: 400, message: 'Bad request' },
            { code: 404, message: 'Not found' },
            { code: 429, message: 'Too many requests' }
          ]
          tags ['ci_catalog']
        end
        params do
          optional :pagination, type: String, values: %w[keyset], default: 'keyset',
            desc: 'Pagination method. Only `keyset` is supported.'
          optional :cursor, type: String, desc: 'Cursor for obtaining the next set of records.'
          optional :order_by, type: String, values: %w[id], default: 'id',
            desc: 'Sort results by the specified field.'
          optional :sort, type: String, values: %w[asc], default: 'asc',
            desc: 'Sort results in ascending order.'
          optional :per_page, type: Integer, values: 1..100, default: 20,
            desc: 'Number of items to list per page.'
        end
        route_setting :authorization, permissions: :read_catalog_bundled_resource, boundary_type: :instance
        get do
          check_rate_limit!(:ci_catalog_bundled_component_list, scope: { ip: ip_address })

          components = ::Ci::Catalog::BundledResources::ListService.new.execute.payload[:components]

          present paginate_with_strategies(components), with: Entities::Ci::Catalog::BundledComponent
        end

        desc 'Get a bundled CI/CD catalog version' do
          detail 'Gets the metadata and readme of one version of a GitLab-maintained catalog resource.'
          success Entities::Ci::Catalog::BundledVersion
          failure [
            { code: 400, message: 'Bad request' },
            { code: 404, message: 'Not found' },
            { code: 429, message: 'Too many requests' }
          ]
          tags ['ci_catalog']
        end
        params do
          requires :server_fqdn, type: String, desc: 'Host name of the server that published the version.'
          requires :full_path, type: String, desc: 'Full path of the catalog resource project.'
          requires :semver, type: String, desc: 'Semantic version, for example `1.2.0`.'
        end
        route_setting :authorization, permissions: :read_catalog_bundled_resource, boundary_type: :instance
        get 'version' do
          check_rate_limit!(:ci_catalog_bundled_component_fetch, scope: { ip: ip_address })

          result = ::Ci::Catalog::BundledResources::VersionFetchService.new(
            **declared_params(include_missing: false).slice(:server_fqdn, :full_path, :semver).symbolize_keys
          ).execute
          render_api_error!(result.message, 404) if result.error?

          present result.payload[:version], with: Entities::Ci::Catalog::BundledVersion
        end

        desc 'Get a bundled CI/CD catalog component' do
          detail 'Gets one bundled component of a GitLab-maintained catalog resource, with its content.'
          success Entities::Ci::Catalog::BundledComponentContent
          failure [
            { code: 400, message: 'Bad request' },
            { code: 404, message: 'Not found' },
            { code: 429, message: 'Too many requests' }
          ]
          tags ['ci_catalog']
        end
        params do
          requires :server_fqdn, type: String, desc: 'Host name of the server that published the component.'
          requires :full_path, type: String, desc: 'Full path of the catalog resource project.'
          requires :semver, type: String, desc: 'Semantic version, for example `1.2.0`.'
          requires :name, type: String, desc: 'Name of the component.'
        end
        route_setting :authorization, permissions: :read_catalog_bundled_resource, boundary_type: :instance
        get 'component' do
          check_rate_limit!(:ci_catalog_bundled_component_fetch, scope: { ip: ip_address })

          result = ::Ci::Catalog::BundledResources::FetchService.new(
            **declared_params(include_missing: false).slice(:server_fqdn, :full_path, :semver, :name).symbolize_keys
          ).execute
          render_api_error!(result.message, 404) if result.error?

          present result.payload[:component], with: Entities::Ci::Catalog::BundledComponentContent,
            content: result.payload[:content]
        end
      end
    end
  end
end
