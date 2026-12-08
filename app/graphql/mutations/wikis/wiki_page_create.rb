# frozen_string_literal: true

module Mutations
  module Wikis
    class WikiPageCreate < BaseMutation
      graphql_name 'WikiPageCreate'

      include FindsWikiPageContainer

      authorize :create_wiki
      authorize_granular_token permissions: :create_wiki,
        boundaries: [
          { boundary_argument: :project_id, boundary_type: :project }
        ]

      argument :project_id,
        ::Types::GlobalIDType[::Project],
        required: false,
        description: 'Global ID of the project the wiki page belongs to.'

      argument :title,
        GraphQL::Types::String,
        required: true,
        description: 'Title of the wiki page.'

      argument :content,
        GraphQL::Types::String,
        required: true,
        description: 'Content of the wiki page.'

      argument :format,
        ::Types::Wikis::WikiPageFormatEnum,
        required: false,
        default_value: 'markdown',
        description: 'Format of the wiki page.'

      field :wiki_page,
        ::Types::Wikis::WikiPageType,
        null: true,
        description: 'Wiki page after mutation.'

      def resolve(title:, content:, format:, project_id: nil)
        raise_resource_not_available_error! unless project_id

        container = find_container(project_id)

        result = ::WikiPages::CreateService.new(
          container: container,
          current_user: current_user,
          params: {
            title: title,
            content: content,
            format: format
          }
        ).execute

        page = result.payload[:page] if result.success?

        {
          wiki_page: page&.find_or_create_meta,
          errors: result.errors
        }
      end
    end
  end
end

Mutations::Wikis::WikiPageCreate.prepend_mod
