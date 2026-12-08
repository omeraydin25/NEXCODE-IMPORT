# frozen_string_literal: true

module Geo
  module ReplicaComparisonState
    extend ActiveSupport::Concern

    included do
      enum :replica_comparison_state, { none: 0, suspected: 1, disagreement: 2 }, prefix: :replica_comparison
    end

    # @return [Boolean] true when this call moved the row from none to suspected, also updating the receiver
    # @note The conditional WHERE keeps an observed disagreement from being downgraded
    #   and makes concurrent reports idempotent.
    def mark_replica_comparison_suspected!
      return false unless persisted?

      updated = self.class
        .where(self.class.primary_key => id, replica_comparison_state: :none)
        .update_all(replica_comparison_state: :suspected) == 1
      return false unless updated

      self.replica_comparison_state = :suspected
      clear_attribute_change(:replica_comparison_state)

      true
    end
  end
end
