# frozen_string_literal: true

module Ai
  module FlowTriggers
    # The values of Ai::FlowTrigger::MERGE_REQUEST_FILTER_FIELDS for a merge request. Each evaluation of a merge
    # request filter must add them, because a rule on a field that the filter data does not have never matches.
    module MergeRequestFilterData
      def self.for(merge_request)
        {
          'created_by_flow' => ::Ai::DuoWorkflows::WorkflowMergeRequest.created_for_merge_request(merge_request).exists?,
          'draft' => merge_request.draft?,
          'closes_blocking_work_item' => closes_blocking_work_item?(merge_request)
        }
      end

      # A closing work item blocks an open work item that the merge request does not close. The state of a closing
      # work item does not count, because MergeRequests::CloseIssueWorker races the trigger worker after a merge.
      # issues.blocking_issues_count cannot give this value, because it also counts the closing work items.
      def self.closes_blocking_work_item?(merge_request)
        ::IssueLink.blocking_links_to_open_issuables(merge_request.merge_request_closing_issues.select(:issue_id))
          .exists?
      end
      private_class_method :closes_blocking_work_item?
    end
  end
end
