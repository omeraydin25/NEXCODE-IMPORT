# frozen_string_literal: true

module Ai
  module DapFactory
    # Every writer of a project's factory (Sync or Publish) takes this lease, so only one runs at a time.
    module WriterLease
      include ::Gitlab::ExclusiveLeaseHelpers

      LEASE_KEY = 'ai:dap_factory:sync'
      LEASE_TTL = 5.minutes

      def self.key(project)
        "#{LEASE_KEY}:#{project.id}"
      end

      private

      def with_writer_lease(project)
        in_lock(WriterLease.key(project), ttl: LEASE_TTL, retries: 0) { yield }
      rescue ::Gitlab::ExclusiveLeaseHelpers::FailedToObtainLockError
        ServiceResponse.error(message: 'Another Sync or Publish is already running for this project',
          reason: :lease_taken)
      end
    end
  end
end
