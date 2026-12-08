# frozen_string_literal: true

module Tooling
  module Danger
    module PipelineConfig
      CI_CONFIG_FILE_PATTERN = %r{\.gitlab-ci\.yml|\.gitlab/ci/}

      ARTIFACTS_WARNING = 'This merge request added or updated artifact settings in CI YAML files.
  Please set restricted access if artifacts contain sensitive data.'

      def check!
        files = artifact_changed_files

        return if files.empty?

        warn ARTIFACTS_WARNING

        return unless helper.ci?

        markdown(<<~MARKDOWN)
          ## Artifact settings updated in CI YAML files

          The following files have updated artifact settings:

          * #{files.map { |path| "`#{path}`" }.join("\n* ")}

          Please verify if these artifacts contain sensitive data. If so, use the `artifacts:access` keyword to restrict download access.

          Example of setting restricted access:
          ```yaml
          artifacts:
            access: developer
          ```
        MARKDOWN
      end

      private

      def artifact_changed_files
        helper.all_changed_files.select do |file|
          file.match?(CI_CONFIG_FILE_PATTERN) &&
            helper.changed_lines(file).any? { |line| line.include?('artifacts:') }
        end
      end
    end
  end
end
