# frozen_string_literal: true

module Vulnerabilities
  module AiTriage
    module CreditCosts
      # Per-run credit rates from billing, keyed by triage and remediation trigger type.
      CREDITS_PER_RUN = {
        sast_false_positive: 1,
        secret_detection_false_positive: 1,
        sast_vulnerability_resolution: 4,
        vulnerability_enrichment: 8
      }.freeze
    end
  end
end
