# frozen_string_literal: true

require 'yaml'

module Keeps
  module Helpers
    module RubocopFixer
      # Handles file manipulation for Rubocop todos
      class FileHelper
        SKIPPED_COPS_HEADER = <<~YAML
          # Cops Keeps::RubocopFixer skips, because RuboCop can't fully fix any file in their todo list.
          # Remove a cop to let the keep pick it again.
        YAML

        # @note Returns the number of exclusions left in the file.
        def remove_exclusions(file, paths)
          lines = File.readlines(file)
          kept = lines.reject { |line| paths.include?(exclusion_path(line)) }

          File.write(file, kept.join)
          kept.count { |line| exclusion_path(line) }
        end

        def skip_cop(file, cop)
          File.write(file, SKIPPED_COPS_HEADER + (skipped_cops(file) | [cop]).sort.to_yaml)
        end

        def skipped_cops(file)
          File.exist?(file) ? Array(YAML.safe_load_file(file)) : []
        end

        private

        def exclusion_path(line)
          line[/\A\s+-\s+['"]?([^'"\s]+)['"]?\s*\z/, 1]
        end
      end
    end
  end
end
