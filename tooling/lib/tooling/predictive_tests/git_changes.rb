# frozen_string_literal: true

require 'open3'

module Tooling
  module PredictiveTests
    # The git side of file-based selection: what changed on master since the map's last capture.
    class GitChanges
      # Specs for the classes that load event and metric definitions.
      DEFINITION_SPEC_PATHS = %w[*metric_definition*_spec.rb *event_definition*_spec.rb].freeze
      DEFINITION_CLASS_PATTERN = '(MetricDefinition|EventDefinition|InternalEvents::EventDefinitions)'
      ALL_DEFINITIONS_PATTERN = '\\.(definitions|all|not_removed|known_event\\?|load_configurations)([^a-z_]|$)'

      # `target_sha` is the master commit a merged results pipeline tests. Without it, the MR base is used.
      def initialize(base_sha:, clickhouse_client:, project_path:, target_sha: nil, git: method(:run_git))
        @base_sha = base_sha
        @target_sha = target_sha.to_s.empty? ? base_sha : target_sha
        @clickhouse_client = clickhouse_client
        @project_path = project_path
        @git = git
      end

      # Files changed on master since the map's last capture. Nil when that can't be worked out.
      def since_last_capture
        captured_sha = previous_captured_sha
        return if captured_sha.empty?

        puts "Previous capture: #{captured_sha}"
        ensure_commits(captured_sha, target_sha)
        # A capture newer than the tested master commit already includes it.
        return [] if commit_time(captured_sha) >= commit_time(target_sha)

        changed = git.call('diff', '--name-only', '--diff-filter=ACMR', "#{captured_sha}..#{target_sha}").split("\n")
        puts "#{changed.size} files changed on master since the last capture"
        changed
      rescue StandardError => e
        puts "Could not compare with the last capture: #{e.message}"
        nil
      end

      # Lines added or removed on master since the capture, by file. Nil on git errors.
      def changed_lines(files)
        return {} if files.empty?

        diff = git.call('diff', '-U0', "#{previous_captured_sha}..#{target_sha}", '--', *files)
        parse_diff(diff)
      rescue StandardError => e
        puts "Could not read master's changed lines: #{e.message}"
        nil
      end

      # Empty on git errors, so new flags still run the full suite.
      # HEAD holds master's changes, so renames can hide a new flag.
      def added_files
        ensure_commits(base_sha)
        git.call('diff', '--name-only', '--no-renames', '--diff-filter=A', base_sha, 'HEAD').split("\n")
      rescue StandardError => e
        puts "Could not list added files: #{e.message}"
        []
      end

      # Nil on git errors, so the caller runs the full suite.
      def files_naming(word)
        git.call('grep', '-l', '-w', '-F', '-e', word).split("\n")
      rescue StandardError => e
        puts "Could not search for #{word}: #{e.message}"
        nil
      end

      # Specs that read every event or metric definition. Nil on git errors.
      def definition_specs
        by_name = git.call('ls-files', '--', *DEFINITION_SPEC_PATHS).split("\n")
        # --all-match checks whole files, so calls split over two lines match.
        by_content = git.call(
          'grep', '-l', '--all-match', '-E', '-e', DEFINITION_CLASS_PATTERN, '-e', ALL_DEFINITIONS_PATTERN,
          '--', '*_spec.rb'
        ).split("\n")
        (by_name + by_content).uniq.sort
      rescue StandardError => e
        puts "Could not search for definition specs: #{e.message}"
        nil
      end

      private

      attr_reader :base_sha, :target_sha, :clickhouse_client, :project_path, :git

      # The newest capture's rows load over about 40 minutes, so start from the one before it.
      # coverage_captures holds one row per capture sha, so this reads a few rows instead of scanning
      # test_coverage_per_file. Rows can sit in unmerged parts, hence the GROUP BY with max().
      def previous_captured_sha
        @previous_captured_sha ||= clickhouse_client.query(<<~SQL, format: 'JSONEachRow').dig(0, 'sha').to_s
          SELECT captured_sha AS sha, max(captured_at) AS captured_at FROM code_coverage.coverage_captures
          WHERE ci_project_path = '#{project_path.gsub("'", "''")}' AND NOT is_qa
          GROUP BY captured_sha ORDER BY captured_at DESC LIMIT 1 OFFSET 1
        SQL
      end

      # File header lines also start with + and -, so read lines only inside hunks.
      def parse_diff(diff)
        file = nil
        in_hunk = false
        diff.each_line(chomp: true).each_with_object({}) do |line, lines|
          if line.start_with?('diff --git ')
            in_hunk = false
          elsif !in_hunk && line.start_with?('+++ b/')
            file = line.delete_prefix('+++ b/')
          elsif line.start_with?('@@')
            in_hunk = true
          elsif in_hunk && line.start_with?('+', '-')
            (lines[file] ||= []) << line[1..]
          end
        end
      end

      # The CI clone is shallow, so a commit may be missing. One commit is enough to compare two trees.
      # Fetch together: fetching a base after its descendant can fail with "bad object".
      def ensure_commits(*shas)
        missing = shas.uniq.reject { |sha| commit?(sha) }
        return if missing.empty?

        git.call('fetch', '--depth=1', 'origin', *missing)
      rescue StandardError => e
        puts "Fetch failed, retrying without telling the server what we have: #{e.message}"
        # Sending no "have" lines stops the server skipping a commit it believes the clone holds.
        git.call('-c', 'fetch.negotiationAlgorithm=noop', 'fetch', '--depth=1', 'origin', *missing)
      end

      def commit_time(sha)
        git.call('show', '-s', '--format=%ct', sha).to_i
      end

      def commit?(sha)
        git.call('cat-file', '-e', "#{sha}^{commit}")
        true
      rescue StandardError
        false
      end

      def run_git(*args)
        out, err, status = Open3.capture3('git', *args)
        # `git grep` exits 1 when it finds zero matches.
        return out if args.first == 'grep' && status.exitstatus == 1 && err.empty?
        raise "git #{args.join(' ')} failed: #{err}" unless status.success?

        out
      end
    end
  end
end
