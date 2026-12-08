# frozen_string_literal: true

module Gitlab
  module Duo
    module RiskAssessment
      # Fixed assessment so the frontend can build the widget, until the backend stores risk assessments:
      # https://gitlab.com/gitlab-org/gitlab/-/merge_requests/273643
      module Placeholder
        Result = Data.define(
          :id, :status, :risk_level, :changed_files_count, :assessed_files_count, :head_sha, :stale,
          :created_at, :completed_at, :duo_workflow_id, :area_results, :criteria_files
        ) do
          # @note Types::BaseObject#id reads the ID from here.
          def to_global_id
            id
          end
        end
        AreaResult = Data.define(
          :name, :layer, :status, :risk_level, :assessed_risk_level, :minimum_level, :files_count, :reason
        )
        CriteriaFile = Data.define(:layer, :commit_sha, :web_path)

        def self.for(merge_request)
          head_sha = merge_request.latest_merge_request_diff&.head_commit_sha || ::Gitlab::Git::SHA1_BLANK_SHA

          Result.new(
            id: ::Gitlab::GlobalId.build(model_name: 'MergeRequests::RiskAssessment', id: merge_request.id),
            status: 'completed',
            risk_level: 'high',
            changed_files_count: 5,
            assessed_files_count: 4,
            head_sha: head_sha,
            stale: false,
            created_at: merge_request.updated_at,
            completed_at: merge_request.updated_at,
            duo_workflow_id: nil,
            area_results: [
              AreaResult.new(
                name: 'database', layer: 'project', status: 'assessed', risk_level: 'high',
                assessed_risk_level: 'medium', minimum_level: 'high', files_count: 2,
                reason: 'Adds a NOT NULL column to a large table.'
              ),
              AreaResult.new(
                name: 'frontend', layer: 'project', status: 'skipped', risk_level: nil,
                assessed_risk_level: nil, minimum_level: nil, files_count: nil,
                reason: "Invalid area: 'rubric' is missing."
              )
            ],
            criteria_files: [
              CriteriaFile.new(
                layer: 'project',
                commit_sha: head_sha,
                web_path: ::Gitlab::Routing.url_helpers.project_blob_path(
                  merge_request.project, "#{head_sha}/#{AreasParser::FILE_PATH}"
                )
              )
            ]
          )
        end
      end
    end
  end
end
