# frozen_string_literal: true

require 'digest'

module Tooling
  module Danger
    module RouletteExperiment
      SALT = 'reviewer-column-2026-08'
      PERCENT_ENV_VAR = 'ROULETTE_HIDE_REVIEWER_COLUMN_PERCENT'
      DEFAULT_HIDDEN_PERCENT = 50
      RISK_LABEL_PREFIX = 'gitlab-bot::risk::'

      def self.hide_reviewer_column?(mr_iid)
        Digest::SHA256.hexdigest("#{SALT}-#{mr_iid}").to_i(16) % 100 < hidden_percent
      end

      # Read on every call rather than memoized, so a CI variable change takes
      # effect on the next pipeline without a code change.
      def self.hidden_percent
        Integer(ENV.fetch(PERCENT_ENV_VAR, DEFAULT_HIDDEN_PERCENT)).clamp(0, 100)
      end

      # Keyword arguments for `roulette.spin`. Low-risk MRs teach a trainee maintainer little, so they
      # go to a maintainer. Without a score, maintainers and trainee maintainers get the same weight.
      # Higher tiers use the gem's default boost for trainee maintainers.
      def self.maintainer_pool_options(risk_tier)
        case risk_tier
        when nil then { maintainer_pool: :maintainers_and_traintainers, traintainer_boost: 0 }
        when 'LOW' then { maintainer_pool: :maintainers }
        else { maintainer_pool: :maintainers_and_traintainers }
        end
      end

      # The MR Risk Labeler adds the label after the first pipeline starts, so that pipeline gets nil.
      def self.risk_tier(labels)
        labels.find { |label| label.start_with?(RISK_LABEL_PREFIX) }&.delete_prefix(RISK_LABEL_PREFIX)&.upcase
      end
    end
  end
end
