# frozen_string_literal: true

module Security
  module SecurityOrchestrationPolicies
    module SyncReason
      REASONS = %i[policy_change force_resync configuration_assigned].freeze
      DEFAULT = :policy_change

      def self.to_params(reason)
        reason = reason.to_sym
        raise ArgumentError, "unknown sync_reason: #{reason}" unless REASONS.include?(reason)

        { 'sync_reason' => reason.to_s }
      end

      def self.from_params(params)
        params = (params || {}).with_indifferent_access
        reason = params[:sync_reason]&.to_sym

        REASONS.include?(reason) ? reason : DEFAULT
      end
    end
  end
end
