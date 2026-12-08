# frozen_string_literal: true

module Vulnerabilities
  module ConsistencyChecks
    class TrackedContextTraversalIdsCheck < BaseCheck
      DRIFT_LOG_MESSAGE = 'Detected drifted tracked context traversal_ids, scheduling a resync'

      def consistent?
        project.security_project_tracked_contexts
          .with_traversal_ids_other_than(project.namespace.traversal_ids)
          .none?
      end

      def fix!
        log(DRIFT_LOG_MESSAGE)

        ::Security::SyncTrackedContextTraversalIdsWorker.perform_async(project.id)
      end
    end
  end
end
