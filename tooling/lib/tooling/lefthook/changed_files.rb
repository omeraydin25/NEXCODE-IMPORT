# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'timeout'
require 'zlib'

module Tooling
  module Lefthook
    class ChangedFiles
      BASE = 'origin/master'
      HEAD = 'HEAD'
      CACHE_DIR = 'tmp/lefthook/changed-files'
      LOCK_WAIT_SECONDS = 20

      def initialize(options, dir: Dir.pwd)
        @options = options
        @dir = dir
      end

      def execute
        files = list
        return false unless files

        $stdout.print(files) # rubocop:disable Gitlab/DirectStdio -- Lefthook reads the list from stdout
        true
      rescue Errno::EPIPE
        true
      end

      def list
        root, head, base = revisions
        return changed_files(BASE, HEAD) unless root

        saved_list(File.join(root, CACHE_DIR), head, base)
      rescue SystemCallError
        changed_files(BASE, HEAD)
      end

      private

      attr_reader :options, :dir

      def saved_list(cache_dir, head, base)
        commits = "#{head}-#{base}-"
        path = File.join(cache_dir, "#{commits}#{Zlib.crc32(options.join("\0"))}")
        return File.read(path) if File.exist?(path)

        FileUtils.mkdir_p(cache_dir)
        with_lock("#{path}.lock") do
          next File.read(path) if File.exist?(path)

          remove_other_lists(cache_dir, commits)
          save(path, changed_files(base, head))
        end
      end

      def with_lock(path)
        File.open(path, File::RDWR | File::CREAT) do |lock|
          wait_for(lock)
          yield
        end
      end

      def wait_for(lock)
        Timeout.timeout(LOCK_WAIT_SECONDS) { lock.flock(File::LOCK_EX) }
      rescue Timeout::Error
        nil
      end

      def remove_other_lists(cache_dir, commits)
        others = Dir.children(cache_dir).reject { |name| name.start_with?(commits) }
        FileUtils.rm_f(others.map { |name| File.join(cache_dir, name) })
      end

      def save(path, files)
        return unless files

        File.write("#{path}.#{Process.pid}", files)
        File.rename("#{path}.#{Process.pid}", path)
        files
      end

      def revisions
        output, status = Open3.capture2('git', 'rev-parse', '--show-toplevel', HEAD, BASE, chdir: dir, err: File::NULL)
        output.split("\n") if status.success?
      end

      def changed_files(base, head)
        merge_base, _status = Open3.capture2('git', 'merge-base', base, head, chdir: dir)
        files, status = Open3.capture2('git', 'diff', '--name-only', "#{merge_base.strip}..#{head}", *options,
          chdir: dir)
        files if status.success?
      end
    end
  end
end
