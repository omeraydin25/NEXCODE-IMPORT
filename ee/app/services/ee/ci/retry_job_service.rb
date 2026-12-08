# frozen_string_literal: true

module EE
  module Ci
    module RetryJobService
      extend ActiveSupport::Concern
      extend ::Gitlab::Utils::Override

      SECURITY_POLICY_BOT_PIPELINE_SOURCES = %w[
        pipeline_execution_policy_schedule
        security_orchestration_policy
      ].freeze

      private

      override :check_access!
      def check_access!(build, variables: [])
        # The bot's role has no retry_job, so automatic retries of the jobs it runs for
        # scheduled policies are allowed here. Protected environments and outdated
        # deployments are still enforced when the new job is processed.
        super unless security_policy_bot_auto_retry?(build, variables)

        begin
          ::Users::IdentityVerification::AuthorizeCi.new(user: current_user, project: project).authorize_run_jobs!
        rescue ::Users::IdentityVerification::Error => e
          raise ::Gitlab::Access::AccessDeniedError, e
        end
      end

      override :check_assignable_runners!
      def check_assignable_runners!(build)
        result = runners_availability_checker.check(build.build_matcher)
        build.drop!(result.drop_reason) unless result.available?
      end

      def security_policy_bot_auto_retry?(job, variables)
        return false unless auto_retry? && variables.blank?
        return false unless current_user&.security_policy_bot? && job.user_id == current_user.id
        return false unless SECURITY_POLICY_BOT_PIPELINE_SOURCES.include?(job.pipeline.source)
        return false unless project.security_policy_bot == current_user
        # Keeps the archived, pending deletion and CI/repository disabled restrictions
        return false unless can?(current_user, :create_pipeline, project)

        ::Feature.enabled?(:auto_retry_security_policy_bot_jobs, project)
      end

      def runners_availability_checker
        ::Gitlab::Ci::RunnersAvailabilityChecker.instance_for(project)
      end
    end
  end
end
