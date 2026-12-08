# frozen_string_literal: true

require 'open3'

module Tooling
  module Lefthook
    class GettextFiles
      RANGE = 'origin/master...HEAD'
      TRANSLATION_CALL = '_('
      FILE_HEADER = 'diff --git '
      DIFF_OPTIONS = %w[--unified=1 --no-renames --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/].freeze

      def initialize(dir: Dir.pwd)
        @dir = dir
      end

      def execute
        $stdout.print(list.map { |file| "#{file}\n" }.join) # rubocop:disable Gitlab/DirectStdio -- Lefthook reads the list from stdout
        true
      rescue Errno::EPIPE
        true
      end

      def list
        diff, status = Open3.capture2('git', 'diff', *DIFF_OPTIONS, RANGE, chdir: dir, binmode: true)
        return [] unless status.success?

        diff.split(/^(?=#{FILE_HEADER})/o)
          .select { |file_diff| file_diff.include?(TRANSLATION_CALL) }
          .map { |file_diff| path(file_diff) }
      end

      private

      attr_reader :dir

      def path(file_diff)
        paths = file_diff.lines.first.delete_prefix(FILE_HEADER).chomp
        old_path = paths[0, (paths.length - 1) / 2]
        old_path.start_with?('"') ? "\"#{old_path[3..]}" : old_path[2..]
      end
    end
  end
end
