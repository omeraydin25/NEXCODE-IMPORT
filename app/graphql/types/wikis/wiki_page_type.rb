# frozen_string_literal: true

module Types
  module Wikis
    class WikiPageType < BaseObject
      graphql_name 'WikiPage'

      connection_type_class Types::CountableConnectionType

      implements Types::Notes::NoteableInterface
      implements Types::TodoableInterface

      description 'A wiki page'

      authorize :read_wiki
      authorize_granular_token permissions: :read_wiki,
        boundaries: [
          { boundary: :container, boundary_type: :project },
          { boundary: :container, boundary_type: :group }
        ]

      expose_permissions Types::PermissionTypes::Wikis::WikiPage

      field :award_emoji, Types::AwardEmojis::AwardEmojiType.connection_type,
        null: true,
        description: 'List of emoji reactions associated with the wiki page.'

      field :id, Types::GlobalIDType[::WikiPage::Meta],
        null: false, description: 'Global ID of the wiki page metadata record.'

      field :slug, GraphQL::Types::String,
        null: true, description: 'URL slug of the wiki page.', method: :canonical_slug

      field :title, GraphQL::Types::String,
        null: false, description: 'Wiki page title.'

      field :subscribed, GraphQL::Types::Boolean,
        null: false,
        description: 'Whether the current user is subscribed to notifications on the wiki page.'

      field :content, GraphQL::Types::String,
        null: true, calls_gitaly: true, description: 'Content of the wiki page.'

      field :last_version, Types::Wikis::WikiPageVersionType,
        null: true,
        calls_gitaly: true,
        experiment: { milestone: '19.7' },
        description: 'Most recent version of the wiki page. Batched for the pages listed by `wikiPages`.'

      field :user_notes_count, GraphQL::Types::Int,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Number of user comments on the wiki page.'

      field :versions, Types::Wikis::WikiPageVersionType.connection_type,
        null: true,
        resolver: Resolvers::Wikis::WikiPageVersionsResolver,
        description: 'Versions of the wiki page, most recent first. ' \
          'This field can only be resolved for one wiki page in any single request.',
        experiment: { milestone: '19.7' },
        connection_extension: Gitlab::Graphql::Extensions::ForwardOnlyExternallyPaginatedArrayExtension,
        calls_gitaly: true do
        extension ::Gitlab::Graphql::Limit::FieldCallCount, limit: 1
      end

      def subscribed
        object.subscribed?(current_user, object.project)
      end

      def content
        object.wiki_page&.content
      end

      def user_notes_count
        BatchLoader::GraphQL.for(object.id).batch(key: :wiki_page_user_notes_count) do |ids, loader|
          counts = Note.count_for_collection(ids, ::WikiPage::Meta.name).index_by(&:noteable_id)

          ids.each { |id| loader.call(id, counts[id]&.count || 0) }
        end
      end

      def web_url
        Gitlab::UrlBuilder.build(object)
      end
    end
  end
end
