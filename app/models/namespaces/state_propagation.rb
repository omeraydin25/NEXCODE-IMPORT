# frozen_string_literal: true

module Namespaces
  class StatePropagation < ApplicationRecord
    self.table_name = 'namespace_state_propagations'

    belongs_to :namespace, class_name: 'Namespace', optional: false

    enum :status, { pending: 0, processing: 1 }, prefix: true
    enum :source_state, Namespace.states, prefix: true
    enum :target_state, Namespace.states, prefix: true

    validates :source_state, presence: true
    validates :target_state, presence: true
    validates :status, presence: true

    scope :pending, -> { status_pending }
    scope :processing, -> { status_processing }
    scope :order_by_created_at_asc, -> { order(created_at: :asc) }
    scope :stuck_processing, ->(threshold) { processing.where(started_at: ..threshold) }
    scope :stale_pending, ->(threshold) { pending.where(created_at: ..threshold) }
    scope :with_namespace_route, -> { preload(namespace: :route) }

    scope :for_self_and_hierarchy, ->(namespace) do
      where('(traversal_ids[1]) = ?', namespace.traversal_ids.first).merge(
        where(namespace_id: namespace.traversal_ids).or(where("traversal_ids @> '{?}'", namespace.id))
      )
    end

    # Records for one namespace are applied in id order, which matches commit order
    # because the transition holds the namespace row lock when it inserts the record.
    #
    # @param namespace_id [Integer]
    # @return [Namespaces::StatePropagation, nil] the oldest record of the namespace, whatever its status
    def self.next_for(namespace_id)
      where(namespace_id: namespace_id).order(:id).first
    end

    def self.counts_by_status
      group(:status).count
    end

    # Copies the current traversal ids onto the records of a namespace and its descendants
    # after the namespace moved to another parent.
    #
    # @param namespace_id [Integer] the moved namespace
    # @param root_id [Integer] the root of the hierarchy it moved out of
    def self.refresh_traversal_ids_for_subtree(namespace_id, root_id:)
      where('(traversal_ids[1]) = ?', root_id)
        .where("traversal_ids @> '{?}'", namespace_id)
        .update_all(
          'traversal_ids = (SELECT namespaces.traversal_ids FROM namespaces ' \
            'WHERE namespaces.id = namespace_state_propagations.namespace_id)'
        )
    end

    # Nested walks overwrite each other's states, so an older record on an ancestor or
    # descendant must finish first. Ids follow commit order because outbox writes take a
    # per-root lock, see {Namespaces::Stateful#insert_state_propagation_outbox}.
    def blocked?
      self.class.for_self_and_hierarchy(namespace).where(id: ...id).exists?
    end

    # Other namespaces in this hierarchy with records that may be waiting on this one, preferring
    # the oldest records. StatePropagationCronWorker picks up namespaces past the limit.
    def overlapping_namespaces(limit)
      waiting_namespace_ids = self.class.for_self_and_hierarchy(namespace)
        .where.not(namespace_id: namespace_id)
        .group(:namespace_id)
        .order(self.class.arel_table[:id].minimum)
        .limit(limit)
        .select(:namespace_id)

      Namespace.id_in(waiting_namespace_ids).preload(:route)
    end

    def claim
      now = Time.current

      self.class.pending.where(id: id)
        .update_all(status: self.class.statuses[:processing], started_at: now, updated_at: now) == 1
    end

    # Returns a processing record to pending so it can be claimed again.
    #
    # @return [Integer] the number of records released, 0 when the record is not processing
    def release
      self.class.processing.where(id: id)
        .update_all(status: self.class.statuses[:pending], started_at: nil, updated_at: Time.current)
    end
  end
end
