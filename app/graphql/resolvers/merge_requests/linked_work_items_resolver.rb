# frozen_string_literal: true

module Resolvers
  module MergeRequests
    class LinkedWorkItemsResolver < BaseResolver
      type [Types::MergeRequests::LinkedWorkItemType], null: true

      CLOSES = Types::MergeRequests::WorkItemLinkTypeEnum.enum[:closes]
      MENTIONED = Types::MergeRequests::WorkItemLinkTypeEnum.enum[:mentioned]
      MAX_ISSUES = 500

      argument :types, [Types::MergeRequests::WorkItemLinkTypeEnum],
        required: false,
        description: 'Filter by link types. Returns all types if not specified.'

      def resolve(types: nil)
        check_rate_limit!

        types = [CLOSES, MENTIONED] if types.blank?

        items = []
        items.concat(closing_items) if types.include?(CLOSES)
        items.concat(mentioned_items) if types.include?(MENTIONED)

        # Cap total results to prevent abuse. Each source (closing/mentioned) is independently
        # limited to MAX_ISSUES, but combined they could reach 2x that number.
        items.first(MAX_ISSUES)
      end

      private

      # @note Shares the limit with the REST closes_issues endpoint. Both link types read the closing issues,
      #   which projects with an external issue tracker load from Gitaly.
      # @see API::MergeRequests#check_merge_request_closes_issues_rate_limit!
      def check_rate_limit!
        return unless object.target_project.has_external_issue_tracker?
        return unless throttled?

        raise_resource_not_available_error!(Gitlab::ApplicationRateLimiter.throttled_error_message)
      end

      # @return [Boolean] whether the request is over the limit
      def throttled?
        request = context[:request]

        scope = if current_user
                  { user: current_user }
                else
                  # GraphqlChannel carries no request; the ActionCable worker sets IpAddressState.
                  ip = request&.ip.presence || ::Gitlab::IpAddressState.current.presence
                  return true unless ip

                  { ip: ip }
                end

        if request
          ::Gitlab::ApplicationRateLimiter.throttled_request?(request, current_user, :merge_request_closes_issues,
            scope: scope)
        else
          ::Gitlab::ApplicationRateLimiter.throttled?(:merge_request_closes_issues, scope: scope)
        end
      end

      def closing_items
        closing_issues = object.visible_closing_issues_for(current_user).first(MAX_ISSUES)
        linked_work_items_for(closing_issues, CLOSES)
      end

      def mentioned_items
        mentioned_issues = object.issues_mentioned_but_not_closing(current_user).first(MAX_ISSUES)
        linked_work_items_for(mentioned_issues, MENTIONED)
      end

      def linked_work_items_for(issues, link_type)
        issues.filter_map do |issue|
          is_issue = issue.is_a?(Issue)

          ::MergeRequests::LinkedWorkItem.new(
            work_item: is_issue ? issue : nil,
            external_issue: !is_issue ? issue : nil,
            link_type: link_type
          )
        end
      end
    end
  end
end
