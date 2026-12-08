# frozen_string_literal: true

module Mutations
  module Wikis
    class WikiPageDestroy < BaseMutation
      graphql_name 'WikiPageDestroy'

      include FindsWikiPageContainer

      authorize :delete_wiki
      authorize_granular_token permissions: :delete_wiki,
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

      def resolve(slug:, project_id: nil)
        raise_resource_not_available_error! unless project_id

        container = find_container(project_id)

        wiki = Wiki.for_container(container, current_user)
        page = wiki.find_page(slug)

        raise_resource_not_available_error! unless page

        result = ::WikiPages::DestroyService.new(
          container: container,
          current_user: current_user,
          params: {}
        ).execute(page)

        {
          errors: result.errors
        }
      end
    end
  end
end

Mutations::Wikis::WikiPageDestroy.prepend_mod
