#!/usr/bin/env ruby
# frozen_string_literal: true

# Rebuilds spec/support/rest_list_repeated_queries_allowlist.yml from the reports in CI job artifacts.
# See https://docs.gitlab.com/development/api_styleguide/#verifying-with-tests

require 'date'
require 'json'
require 'optparse'
require 'yaml'

module GenerateRestListRepeatedQueriesAllowlist
  ALLOWLIST_PATH = File.expand_path('../spec/support/rest_list_repeated_queries_allowlist.yml', __dir__)
  HEADER = <<~YAML
    # Endpoints and tables allowed to run a query once per row
    # in REST list request specs. See rest_list_repeated_queries.rb.
    # Remove an entry once its N+1 is fixed.
  YAML
  # Seen only in the as-if-FOSS pipeline, which never runs on master, so the reports there can't show them.
  FOSS_ONLY = { 'GET /api/:version/projects/:id/labels' => ['find_namespaces_by_id'] }.freeze
  # Some per-row queries depend on what earlier requests cached, so one run misses them.
  # An entry counts as fixed only when no run has seen it for this many days.
  MAX_UNSEEN_DAYS = 7

  def self.run(argv, allowlist_path: ALLOWLIST_PATH, out: $stdout, today: Time.now.utc.to_date)
    output = allowlist_path
    last_seen_path = nil
    dirs = OptionParser.new do |opts|
      opts.banner = "Usage: #{$PROGRAM_NAME} <folder with downloaded rspec/ artifacts> --last-seen PATH [options]"
      opts.on('--output PATH', 'Where to write the list (default: the allow list itself)') { |path| output = path }
      opts.on('--last-seen PATH', 'JSON file with the day each entry was last seen, updated in place') do |path|
        last_seen_path = path
      end
    end.parse(argv)
    abort 'Pass --last-seen.' unless last_seen_path

    files = dirs.flat_map { |dir| Dir.glob(File.join(dir, '**/rest_list_repeated_queries/*.ndjson')) }
    abort 'No reports found.' if files.empty?

    seen = pairs(build(files))
    current = pairs(YAML.safe_load_file(allowlist_path) || {})
    removable = update_last_seen(last_seen_path, current, seen, today)
    kept = (current - removable) | seen

    missing = seen - current
    removable.each { |pair| out.puts "Can be removed: #{pair.join(': ')}" }
    missing.each { |pair| out.puts "Missing: #{pair.join(': ')}" }

    File.write(output, HEADER + to_list(kept).to_yaml)
    out.puts "#{removable.size} can be removed, #{missing.size} missing. Wrote #{output}"
  end

  # @note An entry with no date yet starts today, so the first run never reports anything as removable.
  # @return [Array] the entries no run has seen for more than MAX_UNSEEN_DAYS
  def self.update_last_seen(path, current, seen, today)
    dates = File.exist?(path) ? JSON.parse(File.read(path)) : {}
    dates = (current | seen).to_h do |pair|
      key = pair.join(': ')
      [key, seen.include?(pair) || !dates.key?(key) ? today.iso8601 : dates[key]]
    end
    File.write(path, JSON.pretty_generate(dates.sort.to_h))
    current.select { |pair| today - Date.iso8601(dates[pair.join(': ')]) > MAX_UNSEEN_DAYS }
  end

  def self.build(files)
    allowlist = Hash.new { |hash, endpoint| hash[endpoint] = [] }
    FOSS_ONLY.each { |endpoint, tables| allowlist[endpoint] |= tables }
    files.each do |file|
      File.foreach(file) do |line|
        finding = JSON.parse(line)
        allowlist[finding['endpoint']] |= [finding['table']] if finding['table']
      end
    end
    allowlist
  end

  def self.pairs(list)
    list.flat_map { |endpoint, tables| tables.map { |table| [endpoint, table] } }
  end

  def self.to_list(pairs)
    pairs.group_by(&:first).sort.to_h { |endpoint, entries| [endpoint, entries.map(&:last).sort] }
  end
end

GenerateRestListRepeatedQueriesAllowlist.run(ARGV) if $PROGRAM_NAME == __FILE__
