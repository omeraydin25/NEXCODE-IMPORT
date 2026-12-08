# frozen_string_literal: true

module Namespaces
  module Stateful
    # State Preservation allows the state machine to "remember" the state a namespace
    # was in before a transition, so it can be restored later when a corresponding
    # reverse transition occurs.
    #
    # Example flow:
    #   1. Namespace is in :archived state
    #   2. User triggers :schedule_deletion -> state becomes :deletion_scheduled
    #      - The previous state (:archived) is saved to state_metadata
    #   3. User triggers :cancel_deletion -> state is restored to :archived
    #      - The preserved state is read and used to determine the target state
    #      - The preserved state is then cleared from state_metadata
    #
    # Without preservation, cancel_deletion would always return to :ancestor_inherited,
    # losing the fact that the namespace was archived before deletion was scheduled.
    #
    # ## How STATE_MEMORY_CONFIG works
    #
    # The config maps preserve events to their corresponding restore events:
    #
    #   STATE_MEMORY_CONFIG = {
    #     schedule_deletion: :cancel_deletion   # key = preserve, value = restore
    #   }
    #
    # Preserved states are stored in state_metadata under the preserve event's name:
    #
    #   state_metadata = {
    #     'preserved_states' => {
    #       'schedule_deletion' => 'archived'
    #     }
    #   }
    #
    # When a restore event occurs (e.g., :cancel_deletion), we perform a reverse
    # lookup using Hash#key to find the corresponding preserve event, then use
    # that key to retrieve and clear the preserved state.
    module StatePreservation
      # Maps events that should preserve state to their corresponding restore events.
      # Key: event that triggers state preservation (saves the "from" state)
      # Value: event that triggers state restoration (restores to the saved state)
      #
      # @example With schedule_deletion => cancel_deletion
      #   # When :schedule_deletion fires, the current state is saved
      #   # When :cancel_deletion fires, the saved state is restored and cleared
      #
      # @example With start_deletion => reschedule_deletion
      #   # When :start_deletion fires on a child namespace (not explicitly scheduled),
      #   # the current state is saved so it can be restored if deletion fails
      #   # When :reschedule_deletion fires, the saved state is restored and cleared
      STATE_MEMORY_CONFIG = {
        schedule_deletion: :cancel_deletion,
        start_deletion: :reschedule_deletion,
        schedule_transfer: [:complete_transfer, :cancel_transfer]
      }.freeze

      # start_deletion fires from any state, but reschedule_deletion only restores these three;
      # preserving anything else writes a value that is never read and fails schema validation.
      RESTORABLE_FROM_STATES = {
        start_deletion: %i[ancestor_inherited archived deletion_scheduled]
      }.freeze

      private

      # Main entry point called during state transitions.
      # Handles both preservation (on preserve events) and cleanup (on restore events).
      #
      # @param transition [StateMachine::Transition] the current transition object
      def handle_state_preservation(transition)
        preserve_event = preserve_event_for(transition.event)

        if preserve_event
          # This is a restore event (e.g., :cancel_deletion)
          # Clean up the preserved state since restoration is complete
          clear_preserved_state(preserve_event)
        elsif save_previous_state?(transition)
          # This is a preserve event (e.g., :schedule_deletion)
          # Save the current state so we can restore it later
          save_preserved_state(transition.event, transition.from_name)
        end
      end

      # Skips an inherited state, so a restore cannot bring back a state the parent no longer has,
      # unless the namespace is entering a non-propagated state.
      #
      # @param transition [StateMachine::Transition] the current transition object
      # @return [Boolean] true if the event saves the from-state so a restore event can bring it back
      def save_previous_state?(transition)
        event = transition.event
        from_name = transition.from_name

        return false unless preserve_previous_state?(event)
        return false unless restorable_from_state?(event, from_name)

        # Always save when entering a non-propagated state, so neither it nor its descendants have to walk up
        # the ancestors to find the state it replaced.
        return true if NON_PROPAGATED_STATES.include?(transition.to_name)

        parent_state = restore_floor
        return true unless restorable_to?(event, parent_state)
        return false if inherited_from_parent?(from_name, parent_state)

        true
      end

      # Checks if a preserve event's from-state can be restored later.
      #
      # @param event [Symbol] the preserve event
      # @param from_name [Symbol] the state being transitioned from
      # @return [Boolean] true if the from-state may be preserved
      def restorable_from_state?(event, from_name)
        restorable = RESTORABLE_FROM_STATES[event]
        return true unless restorable

        restorable.include?(from_name)
      end

      # @param from_name [Symbol] the state being transitioned from
      # @param parent_state [Symbol] the parent's propagated state
      # @return [Boolean] true if the from-state does not rank higher than the parent's state
      def inherited_from_parent?(from_name, parent_state)
        StatePrecedence::STATE_PRECEDENCE[from_name] <= StatePrecedence::STATE_PRECEDENCE[parent_state]
      end

      # @param event [Symbol] the preserve event
      # @param state_name [Symbol, nil] the parent's propagated state
      # @return [Boolean] true if every restore event of `event` can move into `state_name`
      def restorable_to?(event, state_name)
        Array(STATE_MEMORY_CONFIG[event]).all? { |restore_event| reachable_states(restore_event).include?(state_name) }
      end

      # Checks if the given event should trigger state preservation.
      #
      # @param event [Symbol] the transition event
      # @return [Boolean] true if this event should save the current state
      def preserve_previous_state?(event)
        STATE_MEMORY_CONFIG.key?(event)
      end

      # Finds the preserve event that corresponds to a given restore event.
      # Performs a reverse lookup on STATE_MEMORY_CONFIG.
      # Supports both single restore events and arrays of restore events.
      #
      # This is needed because preserved states are stored under the preserve event's name.
      # When handling a restore event like :cancel_deletion, we need to find its
      # corresponding preserve event (:schedule_deletion) to look up and clear the
      # preserved state.
      #
      # @example
      #   preserve_event_for(:cancel_deletion)   # => :schedule_deletion
      #   preserve_event_for(:complete_transfer)  # => :schedule_transfer
      #   preserve_event_for(:cancel_transfer)      # => :schedule_transfer
      #   preserve_event_for(:schedule_deletion)  # => nil (not a restore event)
      #
      # @param restore_event [Symbol] the restore event (e.g., :cancel_deletion)
      # @return [Symbol, nil] the corresponding preserve event, or nil if not found
      def preserve_event_for(restore_event)
        STATE_MEMORY_CONFIG.find { |_, restore| Array(restore).include?(restore_event) }&.first
      end

      # Persists the current state to state_metadata before transitioning.
      # Stored under 'preserved_states' hash, keyed by the event name.
      #
      # @param event [Symbol] the preserve event (used as storage key)
      # @param state_name [Symbol] the state to preserve
      def save_preserved_state(event, state_name)
        state_metadata['preserved_states'] ||= {}
        state_metadata['preserved_states'][event.to_s] = state_name.to_s
      end

      # Removes the preserved state after restoration is complete.
      # Cleans up the 'preserved_states' hash if it becomes empty.
      #
      # @param event [Symbol] the preserve event whose state should be cleared
      def clear_preserved_state(event)
        return unless state_metadata['preserved_states']

        state_metadata['preserved_states'].delete(event.to_s)
        state_metadata.delete('preserved_states') if state_metadata['preserved_states'].empty?
      end

      # Retrieves the preserved state for a given preserve event.
      #
      # @param event [Symbol] the preserve event (e.g., :schedule_deletion)
      # @return [Symbol, nil] the preserved state name, or nil if none exists
      def preserved_state(event)
        state_metadata.dig('preserved_states', event.to_s)&.to_sym
      end

      # Checks if the preserved state matches a target state.
      # Used in transition guards to determine the correct restore target.
      #
      # @param event [Symbol] the preserve event to check
      # @param target_state [Symbol] the state to compare against
      # @return [Boolean] true if the preserved state matches the target
      def should_restore_to?(event, target_state)
        preserved_state(event) == target_state
      end

      # The least restrictive state a restore may land on: the parent's propagated state.
      # Without the outbox, a parent's state column is not its effective state, so there is no floor.
      #
      # @return [Symbol, nil] the floor, nil when there is none
      def restore_floor
        return unless Feature.enabled?(:namespace_state_propagation_outbox, root_ancestor)

        parent_propagated_state
      end

      # @return [Symbol] the state cancel_deletion restores to
      def cancel_deletion_target
        restore_target(:cancel_deletion, preserved_state(:schedule_deletion)) || :ancestor_inherited
      end

      # Nothing saved means start_deletion fired from a state reschedule_deletion cannot restore.
      #
      # @return [Symbol, nil] the state reschedule_deletion restores to, nil when nothing was saved
      def reschedule_deletion_target
        saved_state = preserved_state(:start_deletion)
        return unless saved_state

        restore_target(:reschedule_deletion, saved_state)
      end

      # A parent state the event cannot move into is no floor, so it does not override the saved state.
      #
      # @param event [Symbol] the restore event
      # @param saved_state [Symbol, nil] the state saved by the matching preserve event
      # @return [Symbol, nil] the higher of the saved state and the parent's state
      def restore_target(event, saved_state)
        floor = restore_floor
        floor = nil unless reachable_states(event).include?(floor)

        StatePrecedence.highest(saved_state, floor)
      end

      # @param event [Symbol] a state machine event
      # @return [Array<Symbol>] the states the event's transitions lead to
      def reachable_states(event)
        self.class.state_machine.events[event].branches.flat_map do |branch|
          branch.state_requirements.flat_map { |requirement| requirement[:to].values }
        end
      end

      # Guard method used in state machine transition definitions.
      #
      # @return [Boolean] true if cancel_deletion should restore to :archived
      def restore_to_archived_on_cancel_deletion?
        cancel_deletion_target == :archived
      end

      # Guard method used in state machine transition definitions.
      #
      # @return [Boolean] true if reschedule_deletion should restore to :archived
      def restore_to_archived_on_reschedule_deletion?
        reschedule_deletion_target == :archived
      end

      # Guard method used in state machine transition definitions.
      #
      # @return [Boolean] true if reschedule_deletion should restore to :ancestor_inherited
      def restore_to_ancestor_inherited_on_reschedule_deletion?
        reschedule_deletion_target == :ancestor_inherited
      end

      # Guard method used in state machine transition definitions.
      #
      # @return [Boolean] true if reschedule_deletion should restore to :deletion_scheduled
      def restore_to_deletion_scheduled_on_reschedule_deletion?
        reschedule_deletion_target == :deletion_scheduled
      end

      # Guard method used in state machine transition definitions.
      # Determines if complete_transfer should restore to :archived state.
      #
      # @return [Boolean] true if the namespace was in archived before transfer was scheduled
      def restore_to_archived_on_complete_transfer?
        preserve_event = preserve_event_for(:complete_transfer)
        should_restore_to?(preserve_event, :archived)
      end

      # Guard method used in state machine transition definitions.
      # Determines if cancel_transfer should restore to :archived state.
      #
      # @return [Boolean] true if the namespace was in archived before transfer was scheduled
      def restore_to_archived_on_cancel_transfer?
        preserve_event = preserve_event_for(:cancel_transfer)
        should_restore_to?(preserve_event, :archived)
      end
    end
  end
end
