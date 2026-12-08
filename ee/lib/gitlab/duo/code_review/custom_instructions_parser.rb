# frozen_string_literal: true

module Gitlab
  module Duo
    module CodeReview
      # Parses a Duo Code Review custom instructions file into instructions. Use it with
      # Gitlab::Duo::TemplateProjectResolver#resolve.
      class CustomInstructionsParser < ::Gitlab::Duo::TemplateProjectFileParser
        FILE_PATH = ".gitlab/duo/mr-review-instructions.yaml"

        def file_path
          FILE_PATH
        end

        def invalid_file_message
          'Skipping invalid Duo Code Review custom instructions file'
        end

        def parse(file)
          instructions = load_yaml(file.content)['instructions']
          raise ParseError, "'instructions' must be a list" unless instructions.is_a?(Array)

          location = ::Gitlab::Routing.url_helpers.project_blob_url(file.project, File.join(file.ref, file_path))

          instructions.filter_map do |instruction|
            excludes, includes = Array(instruction['fileFilters']).partition { |p| p.start_with?('!') }

            custom_instruction = ::Gitlab::Duo::CodeReview::CustomInstruction.new(
              name: instruction['name'],
              instructions: instruction['instructions'],
              include_patterns: includes,
              exclude_patterns: excludes.map { |p| p.delete_prefix('!') },
              location: location
            )

            custom_instruction if custom_instruction.valid?
          end
        end
      end
    end
  end
end
