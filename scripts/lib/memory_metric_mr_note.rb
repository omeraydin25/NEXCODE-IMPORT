# frozen_string_literal: true

require 'json'
require 'net/http'
require 'uri'

# Posts a note on the merge request when a memory job warns, so the warning isn't missed in a large
# pipeline. Later warnings update the same note, and a later pipeline that no longer warns updates it
# to say so. Like scripts/post_rspec_test_summary.rb, this only uses the standard library so it runs
# without a bundle.
class MemoryMetricMrNote
  RequestError = Class.new(StandardError)

  MAX_PAGES = 10
  WARNING_EMOJI = ':warning:'

  # @param report [MemoryMetricReport]
  def initialize(report)
    @report = report
  end

  # @note Failures are only logged, so a problem with the note never fails the job.
  # @return [Symbol, nil] :created, :updated or :cleared, or nil if nothing was posted
  def post
    return unless merge_request_pipeline?
    return post_warning if report.warn?

    clear_warning unless report.change.nil?
  rescue StandardError => e
    reason = e.is_a?(RequestError) ? e.message : e.class
    warn "Could not post the memory warning on the merge request (#{reason})"
    nil
  end

  private

  attr_reader :report

  def merge_request_pipeline?
    !ENV['CI_MERGE_REQUEST_IID'].to_s.empty? && !token.to_s.empty?
  end

  def token
    ENV['PROJECT_TOKEN_FOR_CI_SCRIPTS_API_USAGE']
  end

  def marker
    "<!-- memory-metric-warning:#{report.metric_name} -->"
  end

  def existing_note
    (1..MAX_PAGES).lazy
      .map { |page| request(Net::HTTP::Get, "#{notes_path}?per_page=100&page=#{page}") }
      .take_while(&:any?)
      .flat_map(&:itself)
      .find { |note| note['body'].to_s.include?(marker) }
  end

  def post_warning
    note = existing_note

    if note
      update_note(note, warning_body)
      :updated
    else
      request(Net::HTTP::Post, notes_path, body: warning_body)
      :created
    end
  end

  # @note Only a note that still warns is updated, so passing pipelines don't keep editing it.
  def clear_warning
    note = existing_note
    return unless note && note['body'].to_s.include?(WARNING_EMOJI)

    update_note(note, cleared_body)
    :cleared
  end

  def update_note(note, body)
    request(Net::HTTP::Put, "#{notes_path}/#{note['id']}", body: body)
  end

  def warning_body
    <<~BODY
      #{marker}
      #{WARNING_EMOJI} The `#{job_name}` job suggests the changes in this merge request notably increase
      memory use compared with `#{default_branch}`.

      ```plaintext
      #{report.summary.chomp}
      ```

      See the [job](#{ENV['CI_JOB_URL']}) for details. If nothing in these changes explains the increase,
      retry the job, as an unusually slow runner can occasionally read high. Later pipelines update this note.
    BODY
  end

  def cleared_body
    <<~BODY
      #{marker}
      :white_check_mark: The latest `#{job_name}` job no longer suggests the changes in this merge request
      notably increase memory use compared with `#{default_branch}`.

      ```plaintext
      #{report.summary.chomp}
      ```

      See the [job](#{ENV['CI_JOB_URL']}) for details. Later pipelines that warn update this note.
    BODY
  end

  def job_name
    ENV['CI_JOB_NAME']
  end

  def default_branch
    ENV.fetch('CI_DEFAULT_BRANCH', 'master')
  end

  def notes_path
    project = ENV['CI_MERGE_REQUEST_PROJECT_ID'] || ENV['CI_PROJECT_ID']

    "/projects/#{project}/merge_requests/#{ENV['CI_MERGE_REQUEST_IID']}/notes"
  end

  def request(method, path, body: nil)
    uri = URI("#{ENV['CI_API_V4_URL']}#{path}")
    req = method.new(uri, 'PRIVATE-TOKEN' => token, 'Content-Type' => 'application/json')
    req.body = JSON.generate(body: body) if body

    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https') { |http| http.request(req) }
    raise RequestError, "HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

    JSON.parse(response.body)
  end
end
