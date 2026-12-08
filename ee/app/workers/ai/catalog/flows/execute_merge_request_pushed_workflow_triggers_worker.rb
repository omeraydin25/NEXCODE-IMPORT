# frozen_string_literal: true

module Ai
  module Catalog
    module Flows
      class ExecuteMergeRequestPushedWorkflowTriggersWorker
        include Ai::CloudEventsFlowTriggerWorker
        include Ai::MergeRequestFlowTriggerFilterData

        ACTION = 'pushed'

        concurrency_limit -> { 100 }
        idempotent!

        class << self
          def cloud_event_class
            MergeRequests::PushedCloudEvent
          end

          def event_type
            :merge_request
          end

          def action
            ACTION
          end
        end

        private

        def find_resource_and_container(cloud_event)
          merge_request = MergeRequest.find_by_id(cloud_event.event_data[:merge_request_id])

          unless merge_request
            logger.info(structured_payload(message: 'Merge request not found.',
              merge_request_id: cloud_event.event_data[:merge_request_id]))
            return
          end

          [merge_request, merge_request.target_project]
        end

        def feature_enabled?(project)
          Feature.enabled?(:ai_flow_trigger_merge_request_pushed, project.root_ancestor)
        end

        # A later push makes this one stale, so only the job of the latest push starts runs.
        # RunService refuses a non-human pusher with a failure note. A flow's push arrives as its service account
        # with no composite actor, so it never chains: this check also stops a flow from starting itself again.
        def passes_event_checks?(cloud_event, merge_request)
          return false unless merge_request.opened?
          return false unless cloud_event.current_user.human?

          newrev = cloud_event.event_data[:newrev]

          merge_request.source_branch_sha == newrev &&
            diff_updated_by_push?(merge_request, newrev)
        end

        # The diff stays at the old head when the MR reached a diff limit. A push with `merge_request.create`
        # creates the MR at the head of the push, so it has no diff at another head and only Created runs.
        def diff_updated_by_push?(merge_request, newrev)
          merge_request.diff_head_sha == newrev &&
            merge_request.merge_request_diffs.not_by_head_commit_sha(newrev).exists?
        end

        # A filter without an action rule matches every action. Triggers saved before this action existed
        # must not start to run on each push, so the filter must select it.
        def passes_trigger_checks?(flow_trigger, _cloud_event, _merge_request, _parent_workflow)
          flow_trigger.selects_merge_request_action?(ACTION)
        end
      end
    end
  end
end
