# frozen_string_literal: true

module Gitlab
  module Metrics
    module SecretDetection
      module ValidityCheckOutcomes
        OUTCOMES = :validity_check_outcomes_total
        OTHER_TOKEN_TYPE = 'other'

        class << self
          # @param token_type [String, nil] the detection rule id of the finding
          # @param verifier [Symbol] :gitlab, :partner, or :none when no verifier runs
          # @param trigger [Symbol] :pipeline or :manual
          # @param outcome [Symbol, String] a token status, a no-verdict display state, :started or :abandoned
          # @param reason [Symbol] why an :abandoned check gave up, :none otherwise
          # @param count [Integer] the number of findings or checks with this outcome
          # @return [void]
          def increment(token_type:, verifier:, trigger:, outcome:, reason: :none, count: 1)
            outcomes_counter.increment(
              {
                token_type: token_type_label(token_type),
                verifier: verifier.to_s,
                trigger: trigger.to_s,
                outcome: outcome.to_s,
                reason: reason.to_s
              },
              count
            )

            nil
          end

          private

          # @param token_type [String, nil] the detection rule id of the finding
          # @return [String] the rule id when GitLab has a verifier for it, otherwise OTHER_TOKEN_TYPE
          # @note Rule ids can come from custom rulesets, so only ids from the verifier registries are labels.
          def token_type_label(token_type)
            return OTHER_TOKEN_TYPE if token_type.blank?
            return OTHER_TOKEN_TYPE if ::Security::SecretDetection::ValiditySupport.enabled_targets(token_type).empty?

            token_type
          end

          # @return [Prometheus::Client::Counter] the outcomes counter
          def outcomes_counter
            ::Gitlab::Metrics.counter(
              OUTCOMES,
              'Total secret detection validity check outcomes'
            )
          end
        end
      end
    end
  end
end
