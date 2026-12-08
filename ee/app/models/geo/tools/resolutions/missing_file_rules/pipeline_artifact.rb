# frozen_string_literal: true

module Geo
  module Tools
    module Resolutions
      module MissingFileRules
        # @note When pipeline_artifact is named in TYPES, Report artifacts are destroyed,
        # because re-running the pipeline regenerates them.
        # Pipeline variables artifacts cannot be regenerated, so they are kept unless the
        # operator names pipeline_variables in TYPES: see keep?.
        class PipelineArtifact < Default
          # File types destroyed once pipeline_artifact is named in TYPES. A file type added to
          # Ci::PipelineArtifact later is kept until it is added here or to OPT_IN_FILE_TYPES.
          DESTROYABLE_FILE_TYPES = %w[code_coverage code_quality_mr_diff].freeze

          # The file types an operator can opt in. A file type added to Ci::PipelineArtifact later
          # is kept until it is added here, or to DESTROYABLE_FILE_TYPES.
          OPT_IN_FILE_TYPES = %w[pipeline_variables].freeze

          def self.type_name
            'pipeline_artifact'
          end

          def self.model
            ::Ci::PipelineArtifact
          end

          def self.option_names
            OPT_IN_FILE_TYPES
          end

          def keep?(record)
            return true if project_path(record).nil?

            destroyable_file_types.exclude?(record.file_type)
          end

          def keeps_records?
            true
          end

          def preload
            [{ project: :route }]
          end

          def describe(record)
            line = "Ci::PipelineArtifact ##{record.id} (#{record.file_type})"

            path = project_path(record)
            line << " #{path}" if path

            return line unless keep?(record)

            "#{line} kept: #{keep_reason(record)}"
          end

          def dump_extras(record)
            { project_path: project_path(record) }
          end

          private

          # @note Each TYPES name destroys only what it names: pipeline_variables alone also enables this
          #       rule, but must not destroy the report artifacts.
          def destroyable_file_types
            default = types.include?(self.class.type_name) ? DESTROYABLE_FILE_TYPES : []

            default + (OPT_IN_FILE_TYPES & types)
          end

          def keep_reason(record)
            return "has no associated project." if project_path(record).nil?

            file_type = record.file_type
            return "Add TYPES=#{self.class.type_name} to destroy it." if DESTROYABLE_FILE_TYPES.include?(file_type)
            return "its file type is not known to be safe to destroy." unless OPT_IN_FILE_TYPES.include?(file_type)

            "it holds the only copy of the pipeline variables. " \
              "Add TYPES=#{self.class.type_name},#{file_type} to destroy it."
          end
        end
      end
    end
  end
end
