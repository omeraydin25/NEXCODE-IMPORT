# frozen_string_literal: true

module Types
  module Snippets
    class BlobActionInputType < BaseInputObject
      graphql_name 'SnippetBlobActionInputType'
      description 'Represents an action to perform over a snippet file'

      argument :action, Types::Snippets::BlobActionEnum,
        description: 'Type of input action.',
        required: true

      argument :previous_path, GraphQL::Types::String,
        description: 'Previous path of the snippet file.',
        required: false

      argument :file_path, GraphQL::Types::String,
        description: 'Path of the snippet file.',
        required: true

      argument :content, GraphQL::Types::String,
        description: 'Snippet file content.',
        required: false,
        deprecated: {
          reason: 'Use `contentFile`',
          milestone: '19.7'
        }

      argument :content_file, ApolloUploadServer::Upload,
        description: 'Snippet file content, provided as a UTF-8 encoded file upload.',
        see: {
          # rubocop:disable Gitlab/DocumentationLinks/HardcodedUrl -- Compiled into static GraphQL docs; help_page_url would embed an instance URL
          'GraphQL file uploads documentation' => 'https://docs.gitlab.com/api/graphql/getting_started/#file-uploads'
          # rubocop:enable Gitlab/DocumentationLinks/HardcodedUrl
        },
        required: false

      validates mutually_exclusive: [:content, :content_file]
    end
  end
end
