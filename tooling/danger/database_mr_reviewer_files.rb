# frozen_string_literal: true

require "net/http"
require "uri"
require "yaml"

module Tooling
  module Danger
    # Fails when a merge request removes a file that a Database MR Reviewer flow reads.
    module DatabaseMrReviewerFiles
      FLOW_PROJECT_URL = "https://gitlab.com/components/agents-and-flows/database-mr-reviewer"
      FLOW_INPUTS_URL = "#{FLOW_PROJECT_URL}/-/blob/main/flow_inputs.yml".freeze
      FLOW_INPUTS_RAW_URL = "https://gitlab.com/api/v4/projects/components%2Fagents-and-flows%2Fdatabase-mr-reviewer" \
        "/repository/files/flow_inputs.yml/raw?ref=main"
      PROJECT_PATH = "gitlab-org/gitlab"
      WATCHED_DIR = ".ai/"
      OPEN_TIMEOUT = 5
      READ_TIMEOUT = 20

      def check!
        return unless removed_paths.any? { |path| path.start_with?(WATCHED_DIR) }

        flow_inputs = download_flow_inputs
        return unless flow_inputs

        missing = missing_files(flow_inputs)
        fail(construct_message(missing)) if missing.any?
      rescue StandardError => e
        # A gitlab.com error must add no comment to the merge request.
        puts "database_mr_reviewer_files: #{e.class}: #{e.message}. Ignoring."
      end

      private

      def removed_paths
        @removed_paths ||= helper.deleted_files + helper.renamed_files.map { |rename| rename[:before] }
      end

      def download_flow_inputs
        uri = URI(FLOW_INPUTS_RAW_URL)

        response = Net::HTTP.start(
          uri.host, uri.port,
          use_ssl: true,
          open_timeout: OPEN_TIMEOUT,
          read_timeout: READ_TIMEOUT
        ) { |http| http.request(Net::HTTP::Get.new(uri)) }

        return YAML.safe_load(response.body) if response.is_a?(Net::HTTPSuccess)

        puts "database_mr_reviewer_files: #{uri} returned #{response.code} #{response.message}. Ignoring."
        nil
      end

      # @note Skips a flow that reads another project or branch: this merge request does not change those files.
      def missing_files(flow_inputs)
        return {} unless flow_inputs["project"] == PROJECT_PATH

        flow_inputs.fetch("flows", {}).each_with_object(Hash.new { |h, k| h[k] = [] }) do |(flow, inputs), missing|
          next unless inputs["ref"] == helper.mr_target_branch

          inputs.fetch("files", []).each do |path|
            missing[path] << flow if removed_paths.include?(path)
          end
        end
      end

      def construct_message(missing)
        list = missing.map { |path, flows| "- `#{path}`, read by #{flows.map { |f| "`#{f}`" }.join(', ')}" }

        <<~MSG
          This merge request removes files that the [Database MR Reviewer flows](#{FLOW_PROJECT_URL}) read:

          #{list.join("\n")}

          The flows read these files from `#{helper.mr_target_branch}`, so they break when this merge request merges.
          To rename a file, keep the old file in this merge request. After it merges, change the flow and
          [`flow_inputs.yml`](#{FLOW_INPUTS_URL}) to the new path, then remove the old file in a later merge request.
          To remove a file, first change the flow and `flow_inputs.yml` to stop reading it.
        MSG
      end
    end
  end
end
