# frozen_string_literal: true

module Ci
  class BuildCancelService
    include Ci::JobRateLimitable

    def initialize(build, user, force = false)
      @build = build
      @user = user
      @force = force
    end

    def execute
      throttled_response = rate_limited_response
      return throttled_response if throttled_response

      return forbidden unless allowed?
      return unprocessable_entity if !build.cancelable? && !(force && allowed_to_force?)

      cancelled = cancel_build
      record_cancellation if cancelled && Feature.enabled?(:track_job_interventions, build.project)

      ServiceResponse.success(payload: build)
    end

    private

    attr_reader :build, :user, :force
    alias_method :current_user, :user

    def project
      build.project
    end

    def rate_limited_response
      job_rate_limited_response(
        build, key: :job_cancel, per_project_key: :job_cancel_per_project, log_message: 'Job cancel rate limit exceeded'
      )
    end

    def allowed?
      Ability.allowed?(user, :cancel_build, build)
    end

    def allowed_to_force?
      build.force_cancelable? && Ability.allowed?(user, :force_cancel_build, build)
    end

    def forbidden
      ServiceResponse.error(message: 'Forbidden', reason: :forbidden)
    end

    def unprocessable_entity
      ServiceResponse.error(message: 'Unprocessable entity', reason: :unprocessable_entity)
    end

    def cancel_build
      if force
        build.force_cancel
      else
        build.cancel
      end
    end

    def record_cancellation
      Ci::JobIntervention.record_cancellation(build: build, user: user, force: force)
    rescue StandardError => e
      Gitlab::ErrorTracking.track_exception(e, project_id: project.id, job_id: build.id)
    end
  end
end
