# frozen_string_literal: true

module GitlabSubscriptions
  module Trials
    class FirstStepsChecklistPresenter
      include Gitlab::Experiment::Dsl
      include Gitlab::Utils::StrongMemoize

      DISMISS_CALLOUT = 'trial_first_steps_checklist'

      def initialize(group, user:)
        @group = group
        @user = user
      end

      def show_card?
        eligible? && !dismissed? && candidate?
      end

      def attributes
        { groupId: group.id, dismissFeatureName: DISMISS_CALLOUT }
      end

      private

      attr_reader :group, :user

      def eligible?
        user.present? && group.root? && group.trial_active? && group.owned_by?(user)
      end
      strong_memoize_attr :eligible?

      def checklist_experiment
        experiment(:trial_first_steps_checklist, namespace: group, only_assigned: true)
      end
      strong_memoize_attr :checklist_experiment

      # @note Running publishes the assignment, so the card's frontend events carry the experiment context.
      def candidate?
        checklist_experiment.run
        checklist_experiment.assigned.name == :candidate
      end

      def dismissed?
        user.dismissed_callout_for_group?(feature_name: DISMISS_CALLOUT, group: group)
      end
    end
  end
end
