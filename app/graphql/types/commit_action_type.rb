# frozen_string_literal: true

module Types
  class CommitActionType < BaseInputObject
    argument :action, type: Types::CommitActionModeEnum, required: true,
      description: 'Action to perform: create, delete, move, update, or chmod.'
    argument :content, type: GraphQL::Types::String, required: false,
      description: 'Content of the file.',
      deprecated: { reason: 'Use `contentFile`', milestone: '19.7' }
    argument :content_file, type: ApolloUploadServer::Upload, required: false,
      description: 'Content of the file, provided as a file upload.',
      see: {
        # rubocop:disable Gitlab/DocumentationLinks/HardcodedUrl -- Compiled into static GraphQL docs; help_page_url would embed an instance URL
        'GraphQL file uploads documentation' => 'https://docs.gitlab.com/api/graphql/getting_started/#file-uploads'
        # rubocop:enable Gitlab/DocumentationLinks/HardcodedUrl
      }
    argument :encoding, type: Types::CommitEncodingEnum, required: false,
      description: 'Encoding of the file. Default is text.',
      deprecated: { reason: 'Use `contentFile`', milestone: '19.7' }
    argument :execute_filemode, type: GraphQL::Types::Boolean, required: false,
      description: 'Enables/disables the execute flag on the file.'
    argument :file_path, type: GraphQL::Types::String, required: true,
      description: 'Full path to the file.'
    argument :last_commit_id, type: GraphQL::Types::String, required: false,
      description: 'Last known file commit ID.'
    argument :previous_path, type: GraphQL::Types::String, required: false,
      description: 'Original full path to the file being moved.'

    validates mutually_exclusive: [:content, :content_file]
    validates mutually_exclusive: [:content_file, :encoding]
  end
end
