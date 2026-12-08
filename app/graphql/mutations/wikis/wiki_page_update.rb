# frozen_string_literal: true

module Mutations
  module Wikis
    class WikiPageUpdate < BaseMutation
      graphql_name 'WikiPageUpdate'

      include FindsWikiPageContainer

      MISSING_UPDATE_ARGUMENT_ERROR = 'At least one of `title`, `content`, or `format` must be provided.'

      authorize :create_wiki
      authorize_granular_token permissions: :update_wiki,
        boundaries: [
          { boundary_argument: :project_id, boundary_type: :project }
        ]

      argument :project_id,
        ::Types::GlobalIDType[::Project],
        required: false,
        description: 'Global ID of the project the wiki page belongs to.'

      argument :slug,
        GraphQL::Types::String,
        required: true,
        description: 'Slug of the wiki page.'

      argument :title,
        GraphQL::Types::String,
        required: false,
        description: 'New title of the wiki page.'

      argument :content,
        GraphQL::Types::String,
        required: false,
        description: 'New content of the wiki page.'

      argument :format,
        ::Types::Wikis::WikiPageFormatEnum,
        required: false,
        description: 'New format of the wiki page.'

      field :wiki_page,
        ::Types::Wikis::WikiPageType,
        null: true,
        description: 'Wiki page after mutation.'

      def ready?(**args)
        update_args = args.values_at(:title, :content, :format).compact
        raise Gitlab::Graphql::Errors::ArgumentError, MISSING_UPDATE_ARGUMENT_ERROR if update_args.empty?

        super
      end

      def resolve(slug:, project_id: nil, **attributes)
        raise_resource_not_available_error! unless project_id

        container = find_container(project_id)

        wiki = Wiki.for_container(container, current_user)
        page = wiki.find_page(slug)

        raise_resource_not_available_error! unless page

        result = ::WikiPages::UpdateService.new(
          container: container,
          current_user: current_user,
          params: attributes
        ).execute(page)

        updated_page = result.success? ? page : nil

        {
          wiki_page: updated_page&.find_or_create_meta,
          errors: result.errors
        }
      end
    end
  end
end

Mutations::Wikis::WikiPageUpdate.prepend_mod
