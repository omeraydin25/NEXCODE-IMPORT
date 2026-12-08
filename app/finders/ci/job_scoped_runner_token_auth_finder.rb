# frozen_string_literal: true

module Ci
  # Finds the job of a job-scoped runner token and applies the same job checks as a job token.
  # It is a separate finder so the token is never accepted wherever a job token is.
  class JobScopedRunnerTokenAuthFinder < AuthJobFinder
    private

    def find_job_by_token
      # Expiration is checked separately, so an expired token still identifies the job to drop.
      runner_token = ::Ci::JobScopedRunnerToken.decode(token, verify_expiration: false)
      job = runner_token&.job
      return unless job

      raise ExpiredJobTokenError.new('Job token has expired', job: job) if runner_token.expired?

      job
    end
  end
end
