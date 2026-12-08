# frozen_string_literal: true

module Ai
  module Catalog
    class FoundationalFlow
      module RiskAssessment
        # Fields of agent_platform_risk_assessment_context
        # (schema: json_schemas/agent_platform/agent_platform_risk_assessment_context): the areas
        # from the criteria files that the merge request changes.
        module Context
          module_function

          AREAS_CACHE_TTL = 10.minutes

          def call(runtime_context:)
            { "areas" => areas_for(runtime_context.resource) }
          end

          # @note Cached so the run eligibility check and the session's context share one resolution.
          def areas_for(merge_request)
            cache_key = ['risk_assessment', 'areas', merge_request.id, merge_request.diff_head_sha]

            Rails.cache.fetch(cache_key, expires_in: AREAS_CACHE_TTL) do
              result = ::Gitlab::Duo::RiskAssessment::AreasResolver.new(merge_request.project).execute(merge_request)

              result.areas.select(&:valid?).map(&:to_criteria_h)
            end
          end
        end
      end
    end
  end
end
