# frozen_string_literal: true

module API
  module Entities
    class IssueBasic < IssuableEntity
      format_with(:upcase) do |item|
        item.upcase if item.respond_to?(:upcase)
      end

      expose :closed_at,
        documentation: { type: 'DateTime', example: '2022-11-15T08:30:55.232Z', desc: 'Timestamp of when the issue was closed.' }
      expose :closed_by, using: Entities::UserBasic,
        documentation: { type: 'Entities::UserBasic', desc: 'User who closed the issue.' }

      expose :labels, documentation: { type: 'String', is_array: true, example: ['bug'], desc: 'Labels of the issue.' } do |issue, options|
        if options[:with_labels_details]
          ::API::Entities::LabelBasic.represent(issue.labels.sort_by(&:title))
        else
          issue.labels.map(&:title).sort
        end
      end

      expose :milestone, using: Entities::Milestone,
        documentation: { type: 'Entities::Milestone', desc: 'Milestone of the issue.' }
      expose :assignees, using: Entities::UserBasic,
        documentation: { type: 'Entities::UserBasic', is_array: true, desc: 'Users assigned to the issue.' }
      expose :author, using: Entities::UserBasic,
        documentation: { type: 'Entities::UserBasic', desc: 'User who created the issue.' }
      expose :issue_type,
        as: :type,
        format_with: :upcase,
        documentation: {
          type: 'String',
          example: 'ISSUE',
          values: ::WorkItems::TypesFramework::Provider.unfiltered_base_types_for_issues.map(&:upcase),
          desc: 'The type of the issue.'
        }

      expose :assignee, using: ::API::Entities::UserBasic,
        documentation: {
          type: '::API::Entities::UserBasic',
          desc: 'First assignee of the issue. Deprecated. Use `assignees` instead.'
        } do |issue|
        issue.assignees.first
      end

      expose(:user_notes_count,     documentation: { type: 'Integer', desc: 'Number of user notes on the issue.' }) { |issue, options| issuable_metadata.user_notes_count }
      expose(:merge_requests_count, documentation: { type: 'Integer', desc: 'Number of merge requests that close the issue on merge.' }) { |issue, options| issuable_metadata.merge_requests_count }
      expose(:upvotes,              documentation: { type: 'Integer', desc: 'Number of upvotes the issue has received.' }) { |issue, options| issuable_metadata.upvotes }
      expose(:downvotes,            documentation: { type: 'Integer', desc: 'Number of downvotes the issue has received.' }) { |issue, options| issuable_metadata.downvotes }
      expose :start_date,           documentation: { type: 'Date', example: '2022-11-18' }
      expose :due_date,             documentation: { type: 'Date', example: '2022-11-20', desc: 'Due date of the issue.' }
      expose :confidential,         documentation: { type: 'Boolean', desc: 'Whether the issue is confidential.' }
      expose :discussion_locked,
        documentation: { type: 'Boolean', desc: 'Whether comments on the issue are locked to members only.' }
      expose :issue_type,
        documentation: {
          type: 'String',
          example: 'issue',
          desc: 'Type of the issue. Can be `issue`, `incident`, `test_case`, `requirement`, `task`, or `ticket`.'
        }

      expose :web_url,
        documentation: {
          type: 'String', example: 'http://example.com/example/example/issues/14', desc: 'Web URL of the issue.'
        } do |issue|
        Gitlab::UrlBuilder.build(issue)
      end

      expose :time_stats, using: ::API::Entities::IssuableTimeStats,
        documentation: {
          type: '::API::Entities::IssuableTimeStats',
          desc: 'Time statistics for the issue.'
        } do |issue|
        issue
      end

      expose :task_completion_status,
        using: ::API::Entities::TaskCompletionStatus,
        documentation: {
          type: 'Entities::TaskCompletionStatus',
          desc: 'Task completion status of the issue. Includes `count` and `completed_count`.'
        }
    end
  end
end

API::Entities::IssueBasic.prepend_mod_with('API::Entities::IssueBasic', with_descendants: true)
