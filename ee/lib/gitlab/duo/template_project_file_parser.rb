# frozen_string_literal: true

module Gitlab
  module Duo
    # Interface of the parsers that Gitlab::Duo::TemplateProjectResolver#resolve uses.
    class TemplateProjectFileParser
      include ::Gitlab::Loggable

      # Raise it from #parse when the file content is invalid. The resolver records the
      # message on the file instead of reporting it as an application error.
      ParseError = Class.new(StandardError)

      # @return [String] path of the file in each layer's repository
      def file_path
        raise Gitlab::AbstractMethodError
      end

      # @return [Boolean] true to read the file at the default branch's commit SHA and expose that SHA
      def pin_commit?
        false
      end

      # @param _file [TemplateProjectResolver::SourceFile]
      # @return [Array] the items of the file
      def parse(_file)
        raise Gitlab::AbstractMethodError
      end

      # @param items [Array] the items of every layer, broadest layer first
      # @return [Array] the final items
      def merge(items)
        items
      end

      def invalid_file_message
        raise Gitlab::AbstractMethodError
      end

      def log_invalid_files(project, files)
        files.select(&:error).each do |file|
          Gitlab::AppJsonLogger.warn(
            build_structured_payload_labkit(
              message: invalid_file_message,
              Labkit::Fields::GL_PROJECT_ID => project.id,
              Labkit::Fields::ERROR_MESSAGE => file.error,
              file_project_id: file.project.id,
              layer: file.layer
            )
          )
        end
      end

      private

      # @param content [String] the content of the file
      # @return [Hash] the parsed YAML
      def load_yaml(content)
        Gitlab::Config::Loader::Yaml.new(content).load_raw!
      rescue Gitlab::Config::Loader::FormatError => e
        raise ParseError, e.message
      end
    end
  end
end
