# frozen_string_literal: true

module Resolvers
  module Security
    class TriageAndRemediationCreditEstimateResolver < BaseResolver
      include ::Mutations::Security::ScanProfiles::TriggerArguments

      type ::Types::Security::TriageAndRemediationCreditEstimateType, null: true
      authorize :read_security_resource, :read_security_scan_profiles
      authorizes_object!

      argument :project_ids, [::Types::GlobalIDType[::Project]],
        required: false,
        validates: { length: { maximum: ::Types::BaseArgument::MAX_ARRAY_SIZE } },
        description: 'Projects to estimate for. Defaults to all non-archived projects in the group and its ' \
          "subgroups. Projects outside the group are ignored (maximum is #{::Types::BaseArgument::MAX_ARRAY_SIZE})."

      argument :triggers, [::Types::Security::ScanProfiles::TriggerInputType],
        required: true,
        description: 'Triggers of the triage and remediation scan profile, with their configuration.'

      alias_method :group, :object

      def resolve(triggers:, project_ids: nil)
        return unless Feature.enabled?(:triage_and_remediation_credit_estimate, group.root_ancestor)

        ::Security::ScanProfiles::CreditEstimateService.new(
          group: group,
          current_user: current_user,
          project_ids: project_ids&.map { |id| id.model_id.to_i },
          triggers: triggers.to_h { |trigger| [trigger.trigger_type.to_sym, effective_configuration(trigger)] }
        ).execute.payload
      end

      private

      # @note Saved profiles fill unset values from the defaults, so the estimate does too.
      def effective_configuration(trigger)
        ::Security::ScanProfiles::Configuration.with_defaults(
          configuration_for(trigger, :triage_and_remediation)&.compact, :triage_and_remediation, trigger.trigger_type
        )
      end
    end
  end
end
