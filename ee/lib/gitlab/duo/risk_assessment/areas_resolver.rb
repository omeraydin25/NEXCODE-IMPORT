# frozen_string_literal: true

module Gitlab
  module Duo
    module RiskAssessment
      class AreasResolver
        Result = Struct.new(:areas, :files, keyword_init: true)

        def initialize(project)
          @project = project
        end

        def execute(merge_request)
          file_paths = merge_request.modified_paths(fallback_on_overflow: true)
          return Result.new(areas: [], files: []) if file_paths.empty?

          resolution = ::Gitlab::Duo::TemplateProjectResolver
            .new(project)
            .resolve(::Gitlab::Duo::RiskAssessment::AreasParser.new)

          Result.new(areas: filter_areas(resolution.items, file_paths), files: resolution.files)
        end

        private

        attr_reader :project

        def filter_areas(areas, file_paths)
          paths = included_paths(file_paths)

          areas.select do |area|
            !area.valid? || paths.any? { |path| area.apply_to?(path) }
          end
        end

        # @note Duo cannot read a file excluded from its context, so the file cannot be rated.
        def included_paths(file_paths)
          result = ::Ai::FileExclusionService.new(project).execute(file_paths)
          return file_paths if result.error?

          result.payload.filter_map do |file_result|
            file_result[:path] unless file_result[:excluded]
          end
        end
      end
    end
  end
end
