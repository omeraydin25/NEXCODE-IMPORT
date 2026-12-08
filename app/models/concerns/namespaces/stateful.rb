# frozen_string_literal: true

module Namespaces
  module Stateful
    extend ActiveSupport::Concern

    # States whose value is inherited by descendants and resolved through ancestor traversal.
    # See ADR 003 - State propagation model:
    # https://handbook.gitlab.com/handbook/engineering/architecture/design-documents/group_and_project_operations_and_state_management/decisions/003_state_propagation_model/
    PROPAGATED_STATES = %i[ancestor_inherited archived deletion_scheduled maintenance].freeze

    # Transient, in-progress states that apply only to the namespace itself and are never propagated.
    NON_PROPAGATED_STATES = %i[creation_in_progress deletion_in_progress transfer_in_progress transfer_scheduled].freeze

    # Preserve event whose saved state is the last propagated state before entering this
    # non-propagated state. Entering a non-propagated state never changes descendants.
    NON_PROPAGATED_STATE_PRESERVE_EVENTS = {
      deletion_in_progress: :start_deletion,
      transfer_scheduled: :schedule_transfer,
      transfer_in_progress: :schedule_transfer
    }.freeze

    included do
      include ::Gitlab::TenantContainerLifecycle::Stateful::TransitionContext
      include TransitionCallbacks
      include StatePreservation
      include TransitionValidation
      include ::Gitlab::TenantContainerLifecycle::Stateful::TransitionLogging
      include StateQuerying

      attribute :state, :integer, limit: 2, default: 0

      enum :state, {
        ancestor_inherited: 0,
        archived: 1,
        deletion_scheduled: 2,
        creation_in_progress: 3,
        deletion_in_progress: 4,
        transfer_in_progress: 5,
        maintenance: 6,
        transfer_scheduled: 7
      }, instance_methods: false

      scope :with_state, ->(states) { where(state: states) }

      state_machine :state, initial: :ancestor_inherited do
        state :creation_in_progress
        state :maintenance

        before_transition :validate_ancestors_state
        before_transition :reset_state_propagation_queued
        # Must run before handle_state_preservation, which clears preserved states on restore events.
        before_transition :capture_last_propagated_state
        before_transition :handle_state_preservation
        before_transition :update_state_metadata
        before_transition on: :schedule_deletion, do: :ensure_transition_user
        before_transition on: :schedule_deletion, do: :set_deletion_schedule_data
        before_transition on: :cancel_deletion, do: :clear_deletion_schedule_data
        before_transition on: :cancel_deletion, do: :clear_deletion_data
        before_transition on: :schedule_transfer, do: :ensure_transition_user
        before_transition on: :schedule_transfer, do: :set_transfer_schedule_data
        before_transition on: :start_transfer, do: :ensure_transition_user
        before_transition on: :start_transfer, do: :set_transfer_data
        before_transition on: :complete_transfer, do: :clear_transfer_data
        before_transition on: :cancel_transfer, from: :transfer_scheduled, do: :clear_transfer_data
        before_transition on: :cancel_transfer, from: :transfer_in_progress, do: :clear_transfer_data_preserving_target
        before_transition on: :schedule_deletion, do: :set_deletion_data
        # Declared after the clear_transfer_data* callbacks: state_machine runs before_transition
        # hooks in declaration order, and those two clear `transfer_last_error`.
        before_transition on: :cancel_transfer, do: :set_transfer_error_data
        before_transition on: :reschedule_deletion, do: :set_deletion_error_data

        event :archive do
          transition ancestor_inherited: :archived
        end

        event :unarchive do
          transition archived: :ancestor_inherited
          transition ancestor_inherited: :ancestor_inherited,
            unless: :remove_ancestor_inherited_transitions?
        end

        event :schedule_deletion do
          transition %i[ancestor_inherited archived] => :deletion_scheduled
        end

        event :start_deletion do
          # Descendant states are not propagated yet, so a descendant stuck in a
          # transient state must not block deletion of its ancestors.
          transition any => :deletion_in_progress
        end

        event :reschedule_deletion do
          transition deletion_in_progress: :ancestor_inherited,
            if: :restore_to_ancestor_inherited_on_reschedule_deletion?
          transition deletion_in_progress: :archived, if: :restore_to_archived_on_reschedule_deletion?
          transition deletion_in_progress: :deletion_scheduled,
            if: :restore_to_deletion_scheduled_on_reschedule_deletion?
          transition deletion_in_progress: :deletion_scheduled
          transition ancestor_inherited: :deletion_scheduled
        end

        event :cancel_deletion do
          transition %i[deletion_scheduled deletion_in_progress] => :archived,
            if: :restore_to_archived_on_cancel_deletion?
          transition %i[deletion_scheduled deletion_in_progress] => :ancestor_inherited
          transition ancestor_inherited: :archived, if: :restore_to_archived_on_cancel_deletion?
          transition ancestor_inherited: :ancestor_inherited,
            unless: :remove_ancestor_inherited_transitions?
        end

        event :schedule_transfer do
          transition %i[ancestor_inherited archived] => :transfer_scheduled
        end

        event :start_transfer do
          transition transfer_scheduled: :transfer_in_progress
        end

        event :complete_transfer do
          transition transfer_in_progress: :archived,
            if: :restore_to_archived_on_complete_transfer?
          transition transfer_in_progress: :ancestor_inherited
        end

        event :cancel_transfer do
          transition %i[transfer_scheduled transfer_in_progress] => :archived,
            if: :restore_to_archived_on_cancel_transfer?
          transition %i[transfer_scheduled transfer_in_progress] => :ancestor_inherited
        end

        after_transition :log_transition
        after_transition to: :archived, do: :invalidate_namespace_descendants_cache
        after_transition from: :archived, do: :invalidate_namespace_descendants_cache
        after_transition to: PROPAGATED_STATES, do: :queue_state_propagation_outbox

        after_failure :update_state_metadata_on_failure
        after_failure :log_transition_failure
      end

      after_sync_traversal_ids :move_state_propagations_to_new_hierarchy,
        unless: -> { previously_new_record? || is_a?(Namespaces::ProjectNamespace) }

      before_commit :insert_state_propagation_outbox
      after_rollback :clear_state_propagation_outbox

      # @note The propagation job publishes the completion event once descendants inherit the new state.
      # @return [Boolean] whether a transition on this object queued a state propagation
      def state_propagation_queued?
        !!@state_propagation_queued
      end

      private

      def remove_ancestor_inherited_transitions?
        false
      end

      def stateful_detail
        namespace_details
      end

      def invalidate_namespace_descendants_cache
        return if is_a?(Namespaces::UserNamespace)

        if is_a?(Namespaces::ProjectNamespace)
          Namespaces::Descendants.expire_for([parent_id])
        else
          Namespaces::Descendants.expire_recursive_for(self)
        end
      end

      def reset_state_propagation_queued
        @state_propagation_queued = nil
      end

      def capture_last_propagated_state(transition)
        preserved_states = state_metadata['preserved_states']
        @last_propagated_state = last_propagated_state(transition.from_name, preserved_states)
      end

      # @param state_name [Symbol] the namespace's current state
      # @param preserved_states [Hash, nil] the namespace's `preserved_states` metadata
      # @return [Symbol, nil] the propagated state the namespace's descendants inherit
      def last_propagated_state(state_name, preserved_states)
        return state_name unless NON_PROPAGATED_STATES.include?(state_name)

        preserve_event = NON_PROPAGATED_STATE_PRESERVE_EVENTS[state_name]
        return unless preserve_event && preserved_states

        preserved_states[preserve_event.to_s]&.to_sym
      end

      # Reads the parent from the database: the loaded association may predate a propagation.
      #
      # @return [Symbol, nil] the propagated state the parent passes down, nil without a parent
      def parent_propagated_state
        return unless parent_id

        state_name, metadata = Namespace.id_in(parent_id).left_joins(:namespace_details)
          .pick(:state, Arel.sql('namespace_details.state_metadata'))

        last_propagated_state(state_name.to_sym, metadata&.dig('preserved_states'))
      end

      def queue_state_propagation_outbox(transition)
        return unless writes_state_propagation_outbox?(transition)

        source_state = (@last_propagated_state || transition.from_name).to_s
        target_state = transition.to_name.to_s

        queued_state_propagations << { source_state: source_state, target_state: target_state }
        @state_propagation_queued = true
      end

      # Inserted right before commit, under a per-root lock held through commit, so outbox ids
      # follow commit order across nested namespaces while the rest of the transaction runs unlocked.
      # Nothing after this takes a row lock, so waiting here cannot deadlock.
      def insert_state_propagation_outbox
        return if queued_state_propagations.empty?

        # Read from the database: a concurrent transfer may have moved this namespace since it was loaded.
        current_traversal_ids = self.class.id_in(id).pick(:traversal_ids)
        acquire_state_propagation_lock(current_traversal_ids.first)

        rows = queued_state_propagations.map do |states|
          states.merge(namespace_id: id, traversal_ids: current_traversal_ids, status: :pending)
        end

        Namespaces::StatePropagation.insert_all!(rows)
        clear_state_propagation_outbox

        run_after_commit { Namespaces::StatePropagationWorker.perform_async(id) }
      end

      def clear_state_propagation_outbox
        @queued_state_propagations = []
      end

      def queued_state_propagations
        @queued_state_propagations ||= []
      end

      def move_state_propagations_to_new_hierarchy
        Namespaces::StatePropagation.refresh_traversal_ids_for_subtree(id, root_id: root_id_before_move)
      end

      # @note Read from the old parent, not the in-memory `traversal_ids`: an ancestor may have moved
      #   after `parent=` loaded them. `lock_both_roots` keeps the old parent's root stable.
      # @return [Integer]
      def root_id_before_move
        old_parent_id = parent_id_before_last_save
        return id unless old_parent_id

        self.class.id_in(old_parent_id).pick(Arel.sql('traversal_ids[1]'))
      end

      def writes_state_propagation_outbox?(transition)
        return false if @last_propagated_state == transition.to_name
        # Without a known inherited state there is nothing on descendants to revert.
        return false if @last_propagated_state.nil? && transition.to_name == :ancestor_inherited

        state_propagation_outbox_enabled?
      end

      def state_propagation_outbox_enabled?
        return false if is_a?(Namespaces::ProjectNamespace)

        Feature.enabled?(:namespace_state_propagation_outbox, root_ancestor)
      end

      def acquire_state_propagation_lock(root_id)
        lock_key = self.class.connection.quote("namespace_state_propagation:#{root_id}")

        self.class.connection.execute("SELECT pg_advisory_xact_lock(hashtextextended(#{lock_key}, 0))")
      end

      def stateful_log_metadata
        { message: 'Namespace state transition', namespace_id: id }
      end
    end

    class_methods do
      # Bulk state update for propagation: only rows in an overwritable state move to `target_state`.
      # Preserved states follow {Namespaces::Stateful::StatePreservation}.
      #
      # @param ids [Array<Integer>] namespace IDs in the batch
      # @param source_state [Symbol] the state the source namespace is leaving, which its descendants inherited
      # @param overwritable_states [Array<Symbol>] states that may be overwritten
      # @param target_state [Symbol] state to move rows to; with :restore, the minimum state
      # @param mode [Symbol] what happens to preserved states:
      #   :overwrite leaves them untouched,
      #   :preserve saves each row's previous state under `preservation_key` when it ranks above `source_state`,
      #   :restore moves each row to the state saved under `preservation_key` (or `target_state` if higher)
      #     and removes it,
      #   :clear removes all of them
      # @param preservation_key [String, nil] preserved_states key used by :preserve and :restore
      # @raise [ArgumentError] if `mode` is not recognized
      # @return [Integer] number of rows whose state changed
      def overwrite_state_in_batch(
        ids, source_state:, overwritable_states:, target_state:, mode: :overwrite, preservation_key: nil
      )
        transaction do
          rows = lock_states(ids, overwritable_states)
          next 0 if rows.empty?

          locked_ids = rows.map(&:first)

          case mode
          when :restore
            restored_count = restore_states(rows, target_state, preservation_key)
            clear_preserved_states(locked_ids)
            restored_count
          when :preserve
            preserve_states(rows, preservation_key, source_state)
            id_in(locked_ids).update_all(state: states[target_state])
          when :clear
            clear_preserved_states(locked_ids)
            id_in(locked_ids).update_all(state: states[target_state])
          when :overwrite
            id_in(locked_ids).update_all(state: states[target_state])
          else
            raise ArgumentError, "Unknown overwrite mode: #{mode.inspect}"
          end
        end
      end

      private

      # Lock namespaces before namespace_details, the same order as a regular transition, to avoid deadlocks.
      #
      # @param ids [Array<Integer>] namespace IDs in the batch
      # @param overwritable_states [Array<Symbol>] states a row must be in to be locked
      # @return [Array<Array(Integer, String)>] locked namespace ID and current state pairs
      def lock_states(ids, overwritable_states)
        with_state(overwritable_states).id_in(ids).order(:id).lock('FOR NO KEY UPDATE').limit(ids.size)
          .pluck(:id, :state)
      end

      # @param rows [Array<Array(Integer, String)>] locked namespace ID and current state pairs
      # @param preservation_key [String] preserved_states key to save each row's state under
      # @param source_state [Symbol] rows save their state only when it ranks above this one
      # @return [void]
      def preserve_states(rows, preservation_key, source_state)
        rows = rows.select { |_, state| ranks_above?(state, source_state) }
        return if rows.empty?

        Namespace::Detail.insert_all(rows.map { |id, _| { namespace_id: id } }, unique_by: :namespace_id)

        rows.group_by(&:last).each do |state, state_rows|
          Namespace::Detail
            .where(namespace_id: state_rows.map(&:first))
            .update_all(
              [
                "state_metadata = jsonb_set(state_metadata, '{preserved_states}', " \
                  "COALESCE(state_metadata -> 'preserved_states', '{}'::jsonb) || " \
                  "jsonb_build_object(?, ?::text), true)",
                preservation_key,
                state
              ]
            )
        end
      end

      # @param state [String, Symbol] a row's current state
      # @param other_state [Symbol] the state to compare against
      # @return [Boolean] true if `state` ranks higher than `other_state`, or `other_state` has no precedence
      def ranks_above?(state, other_state)
        other_precedence = StatePrecedence::STATE_PRECEDENCE[other_state]
        return true unless other_precedence

        StatePrecedence::STATE_PRECEDENCE[state.to_sym] > other_precedence
      end

      # Moves each row to its preserved state, with one UPDATE per distinct state.
      #
      # @param rows [Array<Array(Integer, String)>] locked namespace ID and current state pairs
      # @param minimum_state [Symbol] the least restrictive state a row may be restored to
      # @param preservation_key [String] preserved_states key holding each row's state to restore
      # @return [Integer] number of rows whose state changed
      def restore_states(rows, minimum_state, preservation_key)
        ids = rows.map(&:first)
        preserved_state = Arel.sql("state_metadata -> 'preserved_states' ->> #{connection.quote(preservation_key)}")
        preserved_states = Namespace::Detail
          .where(namespace_id: ids)
          .limit(ids.size)
          .pluck(:namespace_id, preserved_state)
          .to_h

        # A descendant is never restored to a state less restrictive than its parent's.
        rows_by_restored_state = rows.group_by do |id, _state|
          StatePrecedence.highest(preserved_states[id], minimum_state)
        end

        rows_by_restored_state.sum do |restored_state, state_rows|
          changed_ids = state_rows.filter_map { |id, state| id unless state.to_sym == restored_state }
          next 0 if changed_ids.empty?

          id_in(changed_ids).update_all(state: states[restored_state])
        end
      end

      def clear_preserved_states(ids)
        Namespace::Detail
          .where(namespace_id: ids)
          .where("(state_metadata -> 'preserved_states') IS NOT NULL")
          .update_all("state_metadata = state_metadata - 'preserved_states'")
      end
    end
  end
end
