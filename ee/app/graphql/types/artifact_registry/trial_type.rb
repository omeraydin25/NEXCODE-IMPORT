# frozen_string_literal: true

module Types
  module ArtifactRegistry
    class TrialType < BaseObject
      graphql_name 'ArtifactRegistryTrial'
      description 'Artifact Registry trial of an organization, as reported by CustomersDot.'

      authorize :read_artifact_registry_trial
      authorize_granular_token permissions: :read_artifact_registry_trial, boundary: :instance, boundary_type: :instance

      # The CustomersDot status has no policy, so the organization is the policy subject. The status is nil
      # when the organization has no billing anchor, so CustomersDot was never asked.
      Adapter = Struct.new(:status, :organization, :anchor_reason, keyword_init: true) do
        delegate :trial_expires_at, :credits_remaining, :credits_total, :offer_duration_days, :offer_credits,
          to: :status, allow_nil: true

        def declarative_policy_subject
          organization
        end

        def state
          return :not_eligible if status.nil?
          return :active if status.trial_active?
          return :ended if status.trial_ended?

          status.state == :trial_eligible ? :eligible : :not_eligible
        end

        def not_eligible_reason
          return unless state == :not_eligible

          anchor_reason || :not_offered
        end
      end

      field :state, TrialStateEnum,
        null: false,
        description: 'State of the trial.',
        experiment: { milestone: '19.7' }

      field :not_eligible_reason, TrialNotEligibleReasonEnum,
        null: true,
        description: 'Why the organization cannot start a trial. Null unless the state is `NOT_ELIGIBLE`.',
        experiment: { milestone: '19.7' }

      field :expires_on, ::Types::DateType,
        null: true,
        description: 'Last day of the trial, in UTC. Null before a trial starts.',
        experiment: { milestone: '19.7' }

      field :credits, TrialCreditsType,
        null: true,
        description: 'Credits of the trial. Null before a trial starts. On GitLab Self-Managed and GitLab ' \
          'Dedicated, null unless the current user is an administrator.',
        experiment: { milestone: '19.7' }

      field :offer, TrialOfferType,
        null: true,
        description: 'Terms of a new trial. Null unless the state is `ELIGIBLE` and CustomersDot sends valid terms.',
        experiment: { milestone: '19.7' }

      # @note CustomersDot sets expires_at to 23:59:59 UTC on the last day.
      def expires_on
        object.trial_expires_at&.utc&.to_date
      end

      # @note Off GitLab.com the balance covers the whole instance, so only an administrator reads it.
      def credits
        return unless object.trial_expires_at
        return object if ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)

        object if current_user.can_admin_all_resources?
      end

      def offer
        return unless object.state == :eligible

        object if object.offer_duration_days && object.offer_credits
      end
    end
  end
end
