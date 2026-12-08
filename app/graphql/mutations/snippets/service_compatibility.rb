# frozen_string_literal: true

module Mutations
  module Snippets
    # Translates graphql mutation field params to be compatible with those expected by the service layer
    module ServiceCompatibility
      extend ActiveSupport::Concern

      # convert_blob_actions_to_snippet_actions!(args)    -> nil
      #
      # Converts the blob_actions mutation argument into the
      # snippet_actions hash which the service layer expects
      def convert_blob_actions_to_snippet_actions!(args)
        # We need to rename `blob_actions` into `snippet_actions` because
        # it's the expected key param
        args[:snippet_actions] = args.delete(:blob_actions)&.map do |action|
          process_blob_action(action.to_h)
        end

        # Return nil to make it explicit that this method is mutating the args parameter
        nil
      end

      private

      def process_blob_action(action)
        content_file = action.delete(:content_file)
        return action unless content_file

        validate_content_file_size!(content_file)

        action[:content] = read_content_file(content_file)
        action
      end

      def validate_content_file_size!(content_file)
        limit = Gitlab::CurrentSettings.snippet_size_limit
        message = Gitlab::Utils::Bytesize.too_long_message(content_file.size, limit)
        return unless message

        raise Gitlab::Graphql::Errors::ArgumentError, "content #{message}"
      end

      # @note Uploads are read as binary, but snippet content is stored and rendered as UTF-8 text.
      def read_content_file(content_file)
        content = content_file.read.force_encoding(Encoding::UTF_8)
        return content if content.valid_encoding?

        raise Gitlab::Graphql::Errors::ArgumentError, 'contentFile must be UTF-8 encoded'
      end
    end
  end
end
