# frozen_string_literal: true

require 'json'
require 'net/http'
require 'uri'
require_relative 'memory_metric_report'

# Gets the median of the metrics this CI job reported on its latest successful runs on the
# default branch, so memory scripts can compare their results with them.
#
# This uses Net::HTTP rather than the gitlab gem: the gem has no GraphQL support, and
# its artifact download doesn't handle redirects to object storage correctly (see
# scripts/coverage/child_pipeline_artifact_downloader.rb).
class MemoryMetricsBaseline
  # Not every pipeline runs the memory jobs, so look through this many recent ones.
  PIPELINES_TO_SEARCH = 20
  # The median of several runs, so one unusually high or low result doesn't skew the comparison.
  JOBS_TO_COMPARE = 5
  MAX_REDIRECTS = 3

  class << self
    # @return [Hash{String => Float}, nil] the median of each metric, or nil if there's nothing to compare
    #   with, such as when running on the default branch or when the lookup fails
    def fetch
      token = ENV['PROJECT_TOKEN_FOR_CI_SCRIPTS_API_USAGE']
      return if token.to_s.empty? || ENV['CI_COMMIT_REF_NAME'] == ENV['CI_DEFAULT_BRANCH']

      job_ids = latest_job_ids(token).to_a
      return if job_ids.empty?

      # Stops at the first failed download, so a failure is only logged once.
      results = job_ids.lazy.map { |job_id| job_metrics(job_id, token) }.take_while(&:itself).to_a
      medians(results) if results.size == job_ids.size
    rescue StandardError => e
      warn_unavailable(e.class)
    end

    # @param text [String] the contents of an OpenMetrics file
    # @return [Hash{String => Float}] its numeric metrics, ignoring comments and anything else
    def parse(text)
      text.each_line.filter_map do |line|
        name, value = line.split
        next if name.nil? || name.start_with?('#')

        number = Float(value, exception: false)
        [name, number] if number
      end.to_h
    end

    private

    def job_metrics(job_id, token)
      uri = URI(
        "#{ENV['CI_API_V4_URL']}/projects/#{ENV['CI_PROJECT_ID']}/jobs/#{job_id}/artifacts/" \
          "#{ENV.fetch('METRICS_FILE', 'metrics.txt')}"
      )
      response = get_following_redirects(uri, token)
      return warn_unavailable("HTTP #{response.code}") unless response.is_a?(Net::HTTPSuccess)

      parse(response.body)
    end

    def medians(results)
      results.flat_map(&:keys).uniq.to_h do |name| # rubocop:disable Rails/IndexWith -- runs without ActiveSupport
        [name, MemoryMetricReport.median(results.filter_map { |metrics| metrics[name] })]
      end
    end

    # @note Uses one GraphQL request rather than paging through every job in each pipeline.
    # @return [Array<String>, nil] the IDs of this job's latest successful runs on the default branch
    def latest_job_ids(token)
      query = <<~GRAPHQL
        query($path: ID!, $ref: String!, $job: String!) {
          project(fullPath: $path) {
            pipelines(ref: $ref, first: #{PIPELINES_TO_SEARCH}) { nodes { job(name: $job) { id status } } }
          }
        }
      GRAPHQL
      variables = { path: ENV['CI_PROJECT_PATH'], ref: ENV['CI_DEFAULT_BRANCH'], job: ENV['CI_JOB_NAME'] }
      body = { query: query, variables: variables }
      headers = { 'Content-Type' => 'application/json', 'Authorization' => "Bearer #{token}" }
      response = Net::HTTP.post(URI("#{ENV['CI_SERVER_URL']}/api/graphql"), JSON.generate(body), headers)
      return warn_unavailable("HTTP #{response.code}") unless response.is_a?(Net::HTTPSuccess)

      nodes = JSON.parse(response.body).dig('data', 'project', 'pipelines', 'nodes') || []
      jobs = nodes.filter_map { |node| node['job'] }.select { |job| job['status'] == 'SUCCESS' }
      jobs.first(JOBS_TO_COMPARE).map { |job| job.fetch('id').split('/').last }
    end

    # @note The artifacts API can redirect to object storage, so the token is only sent to the GitLab host.
    def get_following_redirects(uri, token)
      headers = { 'PRIVATE-TOKEN' => token }
      response = Net::HTTP.get_response(uri, headers)
      redirects = 0

      while response.is_a?(Net::HTTPRedirection) && redirects < MAX_REDIRECTS
        redirects += 1
        location = URI.join(uri, response['location'])
        headers = {} unless location.host == uri.host
        response = Net::HTTP.get_response(location, headers)
      end

      response
    end

    # @note Only the reason is logged, never the error message, so a token can't end up in the log.
    def warn_unavailable(reason)
      warn "Could not get the #{ENV['CI_DEFAULT_BRANCH']} metrics to compare with (#{reason})"
      nil
    end
  end
end
