# frozen_string_literal: true

module Govern
  module PolicyEngine
    # What one converge write achieved for one setting:
    #
    #   :converge_noop        - nothing to write: the setting already matches.
    #   :converged            - written, and the stored value now matches.
    #   :converge_stale       - the setting changed again after the evaluation,
    #                           so nothing is written, but the new value may
    #                           still violate. The next evaluation decides.
    #   :converge_ineffective - written without error, but the stored value
    #                           still disagrees, so the write path dropped or
    #                           coerced the value.
    #   :converge_conflict    - two enforce policies demand different values,
    #                           so nothing writes the setting.
    #   :converge_rejected    - the write failed, or there was no value to
    #                           write towards.
    class ConvergeOutcome
      # Worst last. A decision covering several settings reports the highest.
      SEVERITY = {
        converge_noop: 0, converged: 1, converge_stale: 2,
        converge_ineffective: 3, converge_conflict: 4, converge_rejected: 5
      }.freeze

      attr_reader :kind, :setting, :note

      # A decision records one row, so the worst outcome speaks for them all.
      def self.aggregate(outcomes)
        worst = outcomes.max_by { |outcome| SEVERITY.fetch(outcome.kind) }

        {
          outcome: worst.kind,
          setting: outcomes.filter_map(&:setting).join(',').presence,
          note: outcomes.map(&:note).join('; ')
        }
      end

      def initialize(kind, setting, note)
        @kind = kind
        @setting = setting
        @note = note
      end
    end
  end
end
