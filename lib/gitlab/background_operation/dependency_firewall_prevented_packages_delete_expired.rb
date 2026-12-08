# frozen_string_literal: true

module Gitlab
  module BackgroundOperation
    # The dependency firewall is EE-only, so EE implements `perform`. The cursor is declared
    # here so a worker row queued before a downgrade to CE still resolves and finishes.
    class DependencyFirewallPreventedPackagesDeleteExpired < BaseOperationWorker
      operation_name :delete_all
      feature_category :dependency_firewall
      cursor :id

      # Rows keep crossing the retention cutoff, so each pass starts again from the lowest id.
      reset_cursor!

      def perform; end
    end
  end
end

Gitlab::BackgroundOperation::DependencyFirewallPreventedPackagesDeleteExpired.prepend_mod
