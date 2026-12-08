# frozen_string_literal: true

module Analytics
  module Orbit
    module Billing
      class GroupAccount
        include ::Gitlab::Utils::StrongMemoize
        include Account

        TRIAL_START_EVENTS = { started: 'orbit_trial_started', failed: 'orbit_trial_start_failed' }.freeze

        def self.access_override_for?(root)
          ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions) &&
            ::Feature.enabled?(:orbit_gitlab_com_access_override, root, type: :ops)
        end

        def initialize(group)
          @group = group
        end

        # A trial that Sales adds in CustomersDot has no trial row, which the promo gate needs for access.
        def record_turned_on(group)
          record_trial_enrollment unless promo_add_on?

          super
        end

        def end_trial_if_over
          return ServiceResponse.error(message: 'The Orbit promo add-on is active') if promo_add_on?
          return ServiceResponse.error(message: 'Trial has not ended') unless trial_over?(live_trial_status)
          return ServiceResponse.error(message: 'Orbit is already off') unless turn_off_covered_groups

          track_trial_ended
          ServiceResponse.success
        rescue ::Gitlab::SubscriptionPortal::ProductTrialResponse::UnavailableError
          raise
        rescue ::Gitlab::SubscriptionPortal::ProductTrialResponse::Error => e
          raise if e.cdot_status == 429

          ::Gitlab::ErrorTracking.track_exception(e, **error_context)
          ServiceResponse.error(message: e.message)
        end

        private

        attr_reader :group

        def indexing_free?
          false
        end

        def licensed?
          group.licensed_feature_available?(:orbit)
        end

        def promo_add_on?
          self.class.access_override_for?(group) ||
            ::GitlabSubscriptions::AddOnPurchase.for_orbit_promo.active.by_namespace(group).exists?
        end
        strong_memoize_attr :promo_add_on?

        def trial_flow?
          true
        end

        # The ended-trials cron only checks groups with Orbit on, so only their trial rows are current.
        def trial_running?
          enabled_namespaces = ::Analytics::KnowledgeGraph::EnabledNamespace.for_root_namespace_id(group.id)
          NamespaceEnrollment.trials_not_ended_for(enabled_namespaces).exists?
        end

        def trial_status
          Trial.request_status_for(group)
        end
        strong_memoize_attr :trial_status

        def live_trial_status
          Trial.status_for(group)
        end

        # An enrolled trial group that CDot reports as `ineligible` has no trial left. CDot also says `ineligible` when
        # its reply has no Orbit block at all, so that state only counts while the flag is on for the group.
        def trial_over?(status)
          return true if status.trial_ended?

          status.state == :ineligible && ::Feature.enabled?(:orbit_end_trial_when_ineligible, group)
        end

        def bills_group?(other)
          other == group
        end

        def trial_covers_group?(other)
          bills_group?(other)
        end

        def trial_policy_subject
          group
        end

        def trial_visible_to?(user, other)
          ::Ability.allowed?(user, :read_orbit_trial, other)
        end

        def trial_offer_visible_to?(user, other)
          ::Ability.allowed?(user, :start_orbit_trial, other)
        end

        def cdot_identity
          { namespace_id: group.id }
        end

        def trial_start_blocker
          indexable = ::Analytics::KnowledgeGraph::EnabledNamespace.new(root_namespace_id: group.id)
          indexable.errors.full_messages.to_sentence unless indexable.valid?
        end

        def record_trial_requested
          NamespaceEnrollment.record_trial(group.id)
        end

        def after_trial_started(user, **)
          record_trial_enrollment

          result = ::Analytics::KnowledgeGraph::ToggleNamespaceService
            .new(group: group, current_user: user, enabled: true).execute
          return result if result.error?

          ServiceResponse.success(payload: { group: group })
        end

        def record_trial_enrollment
          NamespaceEnrollment.convert_beta_to_trial(group.id)
          # The beta cleanup can delete the beta row before the conversion above, which would leave no row.
          NamespaceEnrollment.record_trial(group.id)
        end

        # trial_ended_at is when GitLab turned Orbit off, which can be later than the trial end in CDot.
        def turn_off_covered_groups
          ApplicationRecord.transaction do
            deleted_count = ::Analytics::KnowledgeGraph::EnabledNamespace.for_root_namespace_id(group.id).delete_all
            next false if deleted_count == 0

            group.orbit_namespace_enrollment&.update!(trial_ended_at: Time.current)
            true
          end
        end

        def track_trial_ended
          track_internal_event('orbit_trial_ended', namespace: group)
        end

        def event_context
          { namespace: group }
        end

        def error_context
          { gl_namespace_id: group.id }
        end

        def trial_ended_message
          s_(
            'Orbit|The GitLab Orbit trial for this group has ended. Add GitLab Credits to turn it on again.'
          )
        end

        def trial_required_message
          s_('Orbit|Start a trial to turn on GitLab Orbit for this group.')
        end

        def purchase_required_message
          s_('Orbit|Contact sales to get GitLab Orbit for this group.')
        end

        def trial_start_message(reason)
          {
            forbidden: s_('Orbit|You do not have permission to start a GitLab Orbit trial for this group.'),
            cannot_be_indexed: s_('Orbit|GitLab Orbit could not turn on for this group. Try again.'),
            ineligible: s_('Orbit|Contact sales to get GitLab Orbit for this group.'),
            trial_ended: s_(
              'Orbit|The GitLab Orbit trial has ended. Contact sales to keep using GitLab Orbit.'
            ),
            unavailable: s_('Orbit|GitLab Orbit is not available right now. Try again later.')
          }.fetch(reason)
        end
      end
    end
  end
end
