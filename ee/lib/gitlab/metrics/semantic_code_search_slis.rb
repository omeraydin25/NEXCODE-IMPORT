# frozen_string_literal: true

module Gitlab
  module Metrics
    module SemanticCodeSearchSlis
      include Gitlab::Metrics::SliConfig

      puma_enabled!

      SLI_NAME = :semantic_code_search

      # Matches the `urgency :low` the endpoint declares, so this SLI and its rails_request
      # apdex grade requests against the same threshold. Not yet derived from production
      # percentiles; retune with the endpoint's urgency: https://gitlab.com/gitlab-org/gitlab/-/issues/627671.
      TARGET_S = 5

      LABELS = { feature_category: :semantic_code_search }.freeze

      class << self
        def initialize_slis!
          return unless ::Gitlab::Metrics::Environment.api?

          Gitlab::Metrics::Sli::Apdex.initialize_sli(SLI_NAME, [LABELS])
          Gitlab::Metrics::Sli::ErrorRate.initialize_sli(SLI_NAME, [LABELS])
        end

        def record_apdex(elapsed:)
          success = elapsed < TARGET_S

          Gitlab::Metrics::Sli::Apdex[SLI_NAME].increment(labels: LABELS, success: success)

          Gitlab::AppJsonLogger.info(
            message: 'Semantic Code Search Apdex SLI',
            duration_s: elapsed,
            target_s: TARGET_S,
            success: success
          )
        end

        def record_error_rate(error:)
          Gitlab::Metrics::Sli::ErrorRate[SLI_NAME].increment(labels: LABELS, error: error)

          Gitlab::AppJsonLogger.info(
            message: 'Semantic Code Search Error Rate SLI',
            is_error: error
          )
        end
      end
    end
  end
end
