# frozen_string_literal: true

module Tooling
  module Danger
    module ApiEntities
      ENTITY_FILE = %r{\A(?:ee/)?lib/(?:.+/)?entities/}
      EXPOSE_LINE = /\A[+-]\s*expose\b/

      def adds_entity_field?
        helper.all_changed_files.any? { |file| file.match?(ENTITY_FILE) && new_exposed_names(file).any? }
      end

      private

      # @note Compares names on added and removed lines, so new options on an existing field don't count.
      def new_exposed_names(file)
        added, removed = helper.changed_lines(file).grep(EXPOSE_LINE).partition { |line| line.start_with?('+') }

        added.flat_map { |line| exposed_names(line) } - removed.flat_map { |line| exposed_names(line) }
      end

      # @note A line with no names, like `expose(`, counts as its own name, so it always looks new.
      def exposed_names(line)
        fields = line[/\A[+-]\s*expose\(?\s*((?::\w+\??,?\s*)+)/, 1].to_s.scan(/:(\w+\??)/).flatten
        names = fields + line.scan(/\bas:\s*:(\w+\??)/).flatten

        names.empty? ? [line] : names
      end
    end
  end
end
