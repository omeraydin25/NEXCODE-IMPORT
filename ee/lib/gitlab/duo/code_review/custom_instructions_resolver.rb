# frozen_string_literal: true

module Gitlab
  module Duo
    module CodeReview
      class CustomInstructionsResolver
        def initialize(project)
          @project = project
        end

        def execute(merge_request)
          file_paths = merge_request.diffs.diff_files.map(&:file_path)
          return [] if file_paths.empty?

          parser = ::Gitlab::Duo::CodeReview::CustomInstructionsParser.new
          resolution = ::Gitlab::Duo::TemplateProjectResolver.new(project).resolve(parser)

          parser.log_invalid_files(project, resolution.files)

          instructions = resolution.items
          return [] if instructions.empty?

          filter_instructions(instructions, file_paths)
        end

        private

        attr_reader :project

        def filter_instructions(instructions, file_paths)
          result = ::Ai::FileExclusionService.new(project).execute(file_paths)

          # Return all instructions if file exclusion result is invalid.
          # This ensures we don't accidentally exclude valid instructions due to service errors.
          return instructions if result.error?

          filtered_file_paths = result.payload.filter_map do |file_result|
            file_result[:path] unless file_result[:excluded]
          end

          instructions.select do |instruction|
            filtered_file_paths.any? { |path| instruction.apply_to?(path) }
          end
        end
      end
    end
  end
end
