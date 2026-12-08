# frozen_string_literal: true

require 'json'
require 'net/http'
require 'open3'
require 'time'
require 'uri'

module Tooling
  # Posts one ci step row to Observer for the RuboCop run of a job, with how much of the result cache RuboCop wrote.
  # The job touches STARTED_AT_FILE right before RuboCop starts, and this runs from `after_script`.
  # Observer turns job_id, pipeline_id, project_path and ref into columns, so keep them in the attributes.
  class RubocopCacheMetrics
    STEP = 'rubocop'
    STARTED_AT_FILE = 'tmp/rubocop_run_started_at'
    TARGET_FILES = 'tmp/rubocop_target_files.txt'
    CACHE_ROOT = 'tmp/rubocop_cache'
    CI_STEPS_PATH = '/api/v1/ci_steps'
    HTTP_TIMEOUT_SECONDS = 5

    def initialize(env: ENV)
      @env = env
    end

    def execute
      return log('skipped: RuboCop did not run in this job') unless ran?

      log(JSON.generate(row)) # rubocop:disable Gitlab/Json -- standalone script, the app is not loaded
      post(row)
    rescue StandardError => e
      warn "rubocop_cache_metrics failed: #{e.class}: #{e.message}"
    end

    private

    attr_reader :env

    def log(message)
      $stdout.puts("ci_step_metric #{message}") # rubocop:disable Gitlab/DirectStdio -- CI job output
    end

    def ran?
      File.exist?(STARTED_AT_FILE) && !(mode == 'changed_files' && target_paths.empty?)
    end

    def row
      @row ||= {
        'step' => STEP,
        'started_at' => started_at.iso8601,
        'duration_seconds' => (Time.now.utc - started_at).round(1),
        'attributes' => ci_attributes.merge(cache_attributes)
      }
    end

    def started_at
      @started_at ||= File.mtime(STARTED_AT_FILE).utc
    end

    def ci_attributes
      {
        'job_id' => env['CI_JOB_ID'].to_s,
        'job_name' => env['CI_JOB_NAME'].to_s,
        'pipeline_id' => env['CI_PIPELINE_ID'].to_s,
        'project_path' => env['CI_PROJECT_PATH'].to_s,
        'ref' => env['CI_COMMIT_REF_NAME'].to_s,
        'job_status' => env['CI_JOB_STATUS'].to_s,
        'mode' => mode
      }
    end

    def mode
      mr_iid = env['CI_MERGE_REQUEST_IID'].to_s
      mr_iid = env['FIND_CHANGES_MERGE_REQUEST_IID'].to_s if mr_iid.empty?
      full_run = env['CI_JOB_NAME'] == 'update-static-analysis-cache' || mr_iid.empty? ||
        env['RUN_ALL_RUBOCOP'] == 'true'

      full_run ? 'full' : 'changed_files'
    end

    def cache_attributes
      return { 'cache_present' => 'false' } if groups.empty?

      (source, context), = groups.max_by { |_key, group| [group[:written], group[:files]] }
      total = groups.values.sum { |group| group[:files] }
      written = groups.values.sum { |group| group[:written] }

      {
        'cache_present' => 'true',
        'source_checksum' => source,
        'context_checksum' => context,
        'files_total' => total.to_s,
        'files_written' => written.to_s,
        'files_restored' => (total - written).to_s
      }.merge(inspected_attributes)
    end

    # @note Groups the cache files by [source, context] checksum and counts those written since the run started.
    def groups
      @groups ||= Dir.glob(File.join(CACHE_ROOT, '*', '*', '*')).each_with_object({}) do |path, result|
        next unless File.file?(path)

        group = (result[path.split(File::SEPARATOR)[-3..-2]] ||= { files: 0, written: 0 })
        group[:files] += 1
        group[:written] += 1 if File.mtime(path) >= started_at
      end
    end

    def inspected_attributes
      files = inspected_target_files
      files ? { 'files_inspected' => files.size.to_s } : {}
    end

    # @note `select_existing_files` writes the paths separated by spaces.
    def target_paths
      return [] unless File.exist?(TARGET_FILES)

      File.read(TARGET_FILES).split
    end

    # @note Asks RuboCop which files it inspects, since the cache also holds entries for older file content.
    #   Returns nil when RuboCop fails, so the row has no `files_inspected` instead of a wrong one.
    def inspected_target_files
      paths = mode == 'changed_files' ? target_paths : []
      output, status = Open3.capture2('bundle', 'exec', 'rubocop', '--force-exclusion', '--list-target-files', *paths)
      output.split("\n") if status.success?
    end

    def post(row)
      token = env['GLCI_OBSERVER_AUTH_TOKEN'].to_s
      base_url = env['GLCI_OBSERVER_URL'].to_s
      return log('not posted: Observer variables are not set') if token.empty? || base_url.empty?

      uri = URI.join(base_url, CI_STEPS_PATH)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == 'https'
      http.open_timeout = http.read_timeout = HTTP_TIMEOUT_SECONDS

      request = Net::HTTP::Post.new(uri, 'Content-Type' => 'application/json', 'X-Gitlab-Token' => token)
      request.body = JSON.generate(steps: [row]) # rubocop:disable Gitlab/Json -- standalone script, the app is not loaded
      response = http.request(request)
      log("posted to Observer: HTTP #{response.code}")
    end
  end
end
