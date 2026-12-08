# frozen_string_literal: true

require 'date'
require 'yaml'

require_relative '../domains'
require_relative '../find_tests'

module Tooling
  module PredictiveTests
    # Picks the rspec files that loaded any of the changed source files, using the ClickHouse coverage map.
    # Returns no specs and a reason when the change can't be judged from the map, so the caller runs the full suite.
    class FileBasedSelector
      Result = Struct.new(:specs, :full_suite_reason, keyword_init: true)

      # Spec helpers, shared examples and factories have map rows too. Frontend fixtures run in their own job.
      SOURCE_FILE_REGEX = %r{
        \A(?:#{Tooling::Domains::PATH_PREFIX}(?:ee/)?(?:app|lib)|rubocop|tooling|scripts|danger)/.+\.rb\z|
        \A#{Tooling::Domains::PATH_PREFIX}(?:ee/)?spec/(?!frontend/fixtures/).+(?<!_spec)\.rb\z
      }x
      # Rails compiles these with eval, which per-test coverage records.
      VIEW_FILE_REGEX = %r{\A#{Tooling::Domains::PATH_PREFIX}(?:ee/)?app/(?:views|components)/.+\.(?:haml|erb)\z}
      SPEC_FILE_REGEX = %r{\A#{Tooling::Domains::PATH_PREFIX}(?:ee/)?spec/.+_spec\.rb\z}
      # System specs also depend on frontend code, which the map can't see.
      SYSTEM_SPEC_REGEX = %r{\A#{Tooling::Domains::PATH_PREFIX}(?:ee/)?spec/features/}
      # Frontend code, jest specs and docs.
      IGNORED_FILE_REGEX = %r{
        \A(?:.*\.(?:vue|js|mjs|ts|scss|css|md|snap)\z|(?:ee/)?app/assets/)
      }x
      # Regenerated from code and checked by their own CI jobs, not rspec.
      GENERATED_FILES = %w[
        locale/gitlab.pot
        public/-/graphql/introspection_result.json
        public/-/graphql/introspection_result_no_deprecated.json
        doc/api/openapi/openapi_v3.yaml
        config/routing/gitlab_routes.json
      ].freeze
      # Lint settings read by linters, not rspec.
      LINT_FILE_REGEX = %r{
        \A(?:\.rubocop_todo/.+\.yml|scripts/lint/keela_(?:baseline|excluded)\.yml|
        \.haml-lint\.yml|\.markdownlint-cli2\.yaml|gems/config/rubocop\.yml)\z
      }x
      # Run only by the frontend fixtures job or by each gem's own pipeline.
      OWN_JOB_FILE_REGEX = %r{
        \A(?:#{Tooling::Domains::PATH_PREFIX}(?:ee/)?spec/frontend/fixtures/.+\.rb|
        (?:vendor/)?gems/[^/]+/(?:Gemfile\.lock|\.gitignore|\.rspec|\.rubocop\.yml))\z
      }x
      SKIPPED_FILE_REGEX = Regexp.union(IGNORED_FILE_REGEX, LINT_FILE_REGEX, OWN_JOB_FILE_REGEX)
      FEATURE_FLAG_FILE_REGEX = %r{\A(?:ee/)?config/feature_flags/.+\.yml\z}
      # Code reads these by name. rspec_order_todo.yml changes spec order instead.
      NAMED_DATA_FILE_REGEX = %r{
        \A(?:ee/)?(?:app/validators/json_schemas/.+\.json|spec/fixtures/api/schemas/.+\.json|
        spec/support/(?!rspec_order_todo\.yml\z).+\.ya?ml)\z
      }x
      # Loaded together by glob, so specs reading every definition cover them.
      DEFINITION_FILE_REGEX = %r{\A(?:ee/)?config/(?:events|metrics)/.+\.(?:yml|json)\z}
      # These mention a file name without reading the file.
      NAME_MENTION_ONLY_REGEX = %r{\A(?:\.gitlab/|\.ai/|doc/|doc-locale/|tests\.yml\z)}
      # Work item type definitions load once per process and stay in memory.
      # The coverage map links them to only some of the specs that read them.
      CACHED_DATA_FILE_REGEX = %r{
        \A#{Tooling::Domains::PATH_PREFIX}(?:ee/)?app/models/work_items/types_framework/system_defined/definitions/
      }x
      # ClickHouse rejects queries over 256 KiB, so long path lists are queried in batches.
      BATCH_SIZE = 1_000
      # Capture runs about every 2 hours, so 6 hours without a new row means it has stalled.
      MAX_MAP_AGE_SECONDS = 6 * 60 * 60
      # Past this many specs changed since the last capture, the map is too far behind to trust.
      MAX_RECENT_SPECS = 500
      # A capture's rows finish loading within about 2.5 hours of its start.
      SETTLED_CAPTURE_HOURS = 3
      # Load path roots, stripped from a file path to get its class name.
      CONSTANT_ROOT_REGEX = %r{
        \A#{Tooling::Domains::PATH_PREFIX}(?:ee/)?(?:app/[^/]+/(?:concerns/)?|lib/|spec/support/(?:[^/]+/)?)
      }x
      # Rails reads class names from these, so `http.rb` defines `HTTP`.
      ZEITWERK_FILE = 'config/initializers_before_autoloader/004_zeitwerk.rb'
      INFLECTIONS_FILE = 'config/initializers_before_autoloader/000_inflections.rb'

      # `recent_changed_files` are the files changed on master since the map's last capture, or nil when unknown.
      # `flag_users` finds files naming a flag or data file. Nil on failure.
      # `definition_specs` finds specs reading every event or metric definition. Nil on failure.
      def initialize( # rubocop:disable Metrics/ParameterLists -- the last four are swapped out in specs
        changed_files:, clickhouse_client:, project_path:, flag_users:, definition_specs:, recent_changed_lines:,
        recent_changed_files: [], added_files: [],
        file_exists: File.method(:exist?), static_specs: ->(files) { Tooling::FindTests.new(files).execute },
        glob: Dir.method(:glob), clock: -> { Time.now }
      )
        @changed_files = changed_files
        @added_files = added_files
        @flag_users = flag_users
        @find_definition_specs = definition_specs
        @recent_changed_files = recent_changed_files
        @recent_changed_lines = recent_changed_lines
        @clickhouse_client = clickhouse_client
        @project_path = project_path
        @file_exists = file_exists
        @static_specs = static_specs
        @glob = glob
        @clock = clock
      end

      def execute
        sources, views, own_specs, others = split_files
        # Views skip the Ruby only checks, which read class names from paths.
        mapped = sources + views

        return full_suite("files the map can't judge: #{others.sort.join(', ')}") if others.any?

        hiding = hiding_folders(sources)
        return full_suite("new folder hides a top level module: #{hiding.sort.join(', ')}") if hiding.any?

        caller_specs = master_caller_specs(sources) unless mapped.any? && recent_changed_files.nil?
        return full_suite("can't tell what changed since the last capture") if caller_specs.nil?

        age = map_age_seconds if mapped.any?
        return full_suite("map is stale: newest capture is #{age / 3600} hours old") if age && age > MAX_MAP_AGE_SECONDS

        specs_by_source = specs_for(mapped)
        unmapped = mapped - specs_by_source.keys - new_files_with_own_spec(mapped, own_specs)
        return full_suite("no map rows for: #{unmapped.sort.join(', ')}") if unmapped.any?

        recent_specs = recent_changes(mapped)
        if recent_specs.size > MAX_RECENT_SPECS
          return full_suite("#{recent_specs.size} specs changed since the last capture")
        end

        # Specs changed on master after the capture have no map rows yet.
        # tests.yml adds specs reading data built at boot, unseen by the map.
        specs = (specs_by_source.values.flatten + own_specs + recent_specs + caller_specs + mapped_specs(mapped))
          .grep_v(SYSTEM_SPEC_REGEX)
        Result.new(specs: specs.uniq.select { |spec| @file_exists.call(spec) }.sort, full_suite_reason: nil)
      end

      private

      attr_reader :changed_files, :added_files, :flag_users, :clickhouse_client, :project_path, :recent_changed_files,
        :static_specs

      def split_files
        sources, others = relevant_files.partition { |file| SOURCE_FILE_REGEX.match?(file) }
        views, others = others.partition { |file| VIEW_FILE_REGEX.match?(file) }
        own_specs, others = others.partition { |file| SPEC_FILE_REGEX.match?(file) }
        [sources, views, own_specs, others + sources.grep(CACHED_DATA_FILE_REGEX)]
      end

      def relevant_files
        (judge_data_files(judge_feature_flags(changed_files)) - GENERATED_FILES)
          .reject { |f| SKIPPED_FILE_REGEX.match?(f) }
      end

      # Docs have no map rows, but tests.yml names specs that read them.
      def mapped_specs(sources)
        static_specs.call(sources + changed_files.grep(/\.md\z/))
      end

      # The map holds rows for code files, so judge flags through them.
      def judge_feature_flags(files)
        flags, rest = files.partition { |file| FEATURE_FLAG_FILE_REGEX.match?(file) }
        changes_ruby = rest.any? { |file| SOURCE_FILE_REGEX.match?(file) }
        # A flag moved to another stage is neither new nor deleted.
        moved = flags.map { |flag| File.basename(flag) }.tally.select { |_, count| count > 1 }.keys

        (rest + flags.flat_map do |flag|
          stand_ins_for(flag, changes_ruby && moved.none?(File.basename(flag)))
        end).uniq
      end

      def stand_ins_for(flag, changes_ruby)
        # Only the MR's Ruby uses a new flag, so its specs cover it.
        return [] if changes_ruby && added_files.include?(flag)

        # Docs and frontend hits are dropped later, so they can't stand in for the flag.
        users = flag_users.call(File.basename(flag, '.yml'))&.reject do |file|
          FEATURE_FLAG_FILE_REGEX.match?(file) || SKIPPED_FILE_REGEX.match?(file) || GENERATED_FILES.include?(file)
        end
        return users if users&.any?
        # The MR's own Ruby removed a deleted flag's last uses.
        return [] if users && changes_ruby && !@file_exists.call(flag)

        # An empty search usually means a dynamic name, like `geo_<type>_replication`.
        [flag]
      end

      # Data files lack map rows, so judge them by their readers.
      def judge_data_files(files)
        files.flat_map do |file|
          if DEFINITION_FILE_REGEX.match?(file)
            specs = definition_specs
            readers = definition_readers(file)
            specs && readers ? specs + readers : [file]
          elsif NAMED_DATA_FILE_REGEX.match?(file)
            readers = readers_of(file)
            readers&.any? ? readers : [file]
          else
            [file]
          end
        end.uniq
      end

      def definition_specs
        return @definition_specs if defined?(@definition_specs)

        @definition_specs = @find_definition_specs.call
      end

      # File names often differ from code, so search the names inside.
      def definition_readers(file)
        names = definition_names(file)
        readers = names&.map { |name| readers_of(file, name) }
        readers.flatten.uniq if readers&.none?(&:nil?)
      end

      def definition_names(file)
        return unless @file_exists.call(file)

        data = YAML.safe_load_file(file, permitted_classes: [Date])
        return [File.basename(file, '.*')] unless data.is_a?(Hash)

        events = Array(data['events']).filter_map { |event| event['name'] if event.is_a?(Hash) }
        hll_events = Array(data.dig('options', 'events')).grep(String)
        names = [File.basename(file, '.*'), data['action'], data['key_path'], data['instrumentation_class']]
        [*names, *events, *hll_events].compact.uniq
      rescue StandardError
        nil
      end

      # Definition hits are covered. Non-Ruby readers stay and force the full suite.
      def readers_of(file, name = File.basename(file, '.*'))
        flag_users.call(name)&.reject do |hit|
          hit == file || DEFINITION_FILE_REGEX.match?(hit) || NAME_MENTION_ONLY_REGEX.match?(hit) ||
            SKIPPED_FILE_REGEX.match?(hit) || GENERATED_FILES.include?(hit)
        end
      end

      # New files lack map rows, so specs matching folder and name cover them.
      def new_files_with_own_spec(sources, own_specs)
        spec_keys = own_specs.map { |spec| spec.delete_suffix('_spec.rb').split('/').last(2) }
        (sources & added_files).select { |file| spec_keys.include?(file.delete_suffix('.rb').split('/').last(2)) }
      end

      # A new `gitlab/ai/` folder makes `Ai::` inside `Gitlab` find `Gitlab::Ai`.
      def hiding_folders(sources)
        (sources & added_files).flat_map do |file|
          root = file[CONSTANT_ROOT_REGEX]
          next [] unless root

          dirs = file.delete_prefix(root).split('/')[0...-1]
          dirs.each_index.filter_map do |index|
            # Folders right under a load root are top level modules themselves.
            next if index == 0 || dirs[index] == 'ee'

            folder = root + dirs[0..index].join('/')
            # Only the first new folder can hide a module from existing code.
            folder if new_folder?(folder) && !new_folder?(File.dirname(folder)) && top_level_module?(dirs[index])
          end
        end.uniq
      end

      def new_folder?(folder)
        (@glob.call("#{folder}/**/*.rb") - added_files).empty?
      end

      def top_level_module?(name)
        @glob.call("{,domains/*/}{,ee/}{app/*,app/*/concerns,lib}/{#{name}.rb,#{name}/**/*.rb}").any?
      end

      def recent_changes(sources)
        return [] if sources.empty?

        recent_changed_files.grep(SPEC_FILE_REGEX)
      end

      # Master calls into the MR's classes made after the capture have no map rows yet. Nil when unknown.
      def master_caller_specs(sources)
        return [] if sources.empty?
        return if recent_changed_files.nil?

        master_sources = recent_changed_files.grep(SOURCE_FILE_REGEX) - sources
        return [] if master_sources.empty?

        lines_by_file = @recent_changed_lines.call(master_sources)
        return unless lines_by_file

        names = sources.map { |source| constant_patterns(source) }
        callers = lines_by_file.filter_map do |file, lines|
          patterns = names.map do |qualified, bare, folder|
            folder.nil? || "/#{file}".include?(folder) ? bare : qualified
          end
          file if lines.any? { |line| patterns.any? { |pattern| pattern.match?(line) } }
        end
        specs_for(callers).values.flatten
      end

      # `lib/gitlab/foo_bar.rb` gives `Gitlab::FooBar`. Code in the same folder can write `FooBar` alone.
      def constant_patterns(source)
        parts = source.sub(CONSTANT_ROOT_REGEX, '').delete_suffix('.rb').split('/') - ['ee']
        name = Regexp.escape(camelize(parts.last))
        return [/\b#{name}\b/, /\b#{name}\b/, nil] if parts.size < 2

        [/\b#{Regexp.escape(camelize(parts[-2]))}::#{name}\b/, /\b#{name}\b/, "/#{parts[-2]}/"]
      end

      def camelize(word)
        whole_names.fetch(word) { word.split('_').map { |part| acronyms.fetch(part) { part.capitalize } }.join }
      end

      def whole_names
        @whole_names ||= File.read(ZEITWERK_FILE).scan(/'(\w+)' => '(\w+)'/).to_h
      end

      def acronyms
        @acronyms ||= begin
          names = File.read(INFLECTIONS_FILE).scan(/inflect\.acronym '(\w+)'/).flatten
          names.map(&:downcase).zip(names).to_h
        end
      end

      def full_suite(reason)
        Result.new(specs: [], full_suite_reason: reason)
      end

      # coverage_captures has one row per capture sha, so this reads a few rows instead of scanning
      # test_coverage_per_file.
      def map_age_seconds
        sql = <<~SQL
          SELECT dateDiff('second', max(captured_at), now()) AS age FROM code_coverage.coverage_captures
          WHERE ci_project_path = '#{escape(project_path)}' AND NOT is_qa
        SQL

        clickhouse_client.query(sql, format: 'JSONEachRow').dig(0, 'age').to_i
      end

      # The map keeps stale links, so trust only the newest loaded capture.
      def specs_for(sources)
        sources.each_slice(BATCH_SIZE).each_with_object(Hash.new { |hash, key| hash[key] = [] }) do |batch, memo|
          links = query(batch)
          next if links.empty?

          since = newest_loaded_captures(batch)
          links.each do |row|
            next if row['version'].to_i < since[row['test_file']].to_i

            memo[row['source_file']] << row['test_file']
          end
        end
      end

      # `version` is the start of the capture that last saw the link.
      def query(sources)
        clickhouse_client.query(<<~SQL, format: 'JSONEachRow')
          SELECT DISTINCT source_file, test_file, version FROM code_coverage.test_files_by_source_file FINAL
          WHERE #{links_filter(sources)}
        SQL
      end

      # Skips loading captures, so a half loaded capture only adds spec links.
      def newest_loaded_captures(sources)
        loaded_before = ((@clock.call - (SETTLED_CAPTURE_HOURS * 3600)).to_f * 1000).to_i
        rows = clickhouse_client.query(<<~SQL, format: 'JSONEachRow')
          SELECT test_file, maxIf(version, version < #{loaded_before}) AS since
          FROM code_coverage.test_files_by_source_file
          WHERE ci_project_path = '#{escape(project_path)}'
            AND test_file IN (SELECT test_file FROM code_coverage.test_files_by_source_file WHERE #{links_filter(sources)})
          GROUP BY test_file
        SQL
        rows.to_h { |row| [row['test_file'], row['since'].to_i] }
      end

      def links_filter(sources)
        list = sources.map { |file| "'#{escape(file)}'" }.join(', ')
        <<~SQL.chomp
          ci_project_path = '#{escape(project_path)}'
            AND source_file IN (#{list})
            AND test_file NOT LIKE 'qa/%'
            AND test_file LIKE '%_spec.rb'
        SQL
      end

      def escape(value)
        value.to_s.gsub("'", "''")
      end
    end
  end
end
