# frozen_string_literal: true

module Security
  module Configuration
    class SetSecretPushProtectionService
      def self.execute(current_user:, project:, enable:)
        raise ArgumentError, 'Invalid argument. Either true or false should be passed.' unless [true,
          false].include?(enable)

        if ::Gitlab::CurrentSettings.current_application_settings.secret_push_protection_enforced && !enable
          return ServiceResponse.error(
            message: 'Secret push protection is enforced for all projects in the instance',
            payload: { enabled: nil }
          )
        end

        verdict = settings_gate_verdict(project, current_user, enable)
        return verdict if verdict.is_a?(ServiceResponse)

        ServiceResponse.success(
          payload: {
            enabled: SetProjectSecretPushProtectionService.new(current_user: current_user, subject: project,
              enable: enable).execute,
            warnings: verdict.warning_messages,
            errors: []
          })

      rescue StandardError => e
        ServiceResponse.error(
          message: e.message,
          payload: { enabled: nil }
        )
      end

      # @return [Govern::PolicyEngine::SettingsChangeGate::Verdict, ServiceResponse] the
      #   verdict on a pass or warn, so the caller can attach warning messages to the
      #   success payload; a ServiceResponse error on a refusal, an undecided
      #   evaluation, or a gate fault
      def self.settings_gate_verdict(project, actor, enable)
        verdict = ::Govern::PolicyEngine::SettingsChangeGate
          .for_project(project: project, actor: actor,
            params: { secret_push_protection_enabled: enable ||
              ::Govern::PolicyEngine::ProjectSettingsContext.secret_push_profile_attached?(project) })
          .execute

        return verdict unless verdict.refused? || verdict.undecided?

        if verdict.refused?
          ServiceResponse.error(
            message: verdict.refusal_message,
            payload: { enabled: nil }
          )
        else
          ServiceResponse.error(
            message: ::Govern::PolicyEngine::SettingsChangeGate.undecided_message,
            payload: { enabled: nil }
          )
        end
      rescue StandardError => e
        ::Gitlab::ErrorTracking.track_exception(e, subject_id: project.id)

        ServiceResponse.error(
          message: ::Govern::PolicyEngine::SettingsChangeGate.undecided_message,
          payload: { enabled: nil }
        )
      end
      private_class_method :settings_gate_verdict
    end
  end
end
