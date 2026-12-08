# frozen_string_literal: true

module RuboCop
  module Cop
    module Gitlab
      # Flags reads of a namespace's own `gitlab_subscription`, which Organization billing can override;
      # plan and license checks read `Namespace#actual_gitlab_subscription`.
      #
      # It only sees reads through a namespace: queries that start from GitlabSubscription itself, like
      # `GitlabSubscription.by_hosted_plan_name_uids`, are not flagged, so the todo file is not the full list.
      #
      # @example
      #   # bad
      #   namespace.gitlab_subscription
      #   Namespace.joins(:gitlab_subscription)
      #   Namespace.where(gitlab_subscriptions: { trial: true })
      #
      #   # good
      #   namespace.actual_gitlab_subscription
      class AvoidDirectGitlabSubscriptionUsage < RuboCop::Cop::Base
        MSG = 'Read `actual_gitlab_subscription`, the subscription that applies to the group. ' \
          '`gitlab_subscription` is the group\'s own row and the target of the CustomersDot sync. ' \
          'See https://gitlab.com/gitlab-org/gitlab/-/work_items/635623'

        # A preload alone reads nothing, and the reader's fallback still uses the preloaded association.
        ASSOCIATION_QUERY_METHODS = %i[joins left_joins left_outer_joins].freeze
        SQL_QUERY_METHODS = %i[joins where].freeze
        HASH_CONDITION_METHODS = %i[where not].freeze

        RESTRICT_ON_SEND = [
          :gitlab_subscription, :delegate, *ASSOCIATION_QUERY_METHODS, *SQL_QUERY_METHODS, *HASH_CONDITION_METHODS
        ].uniq.freeze

        # Organizations::Organization#gitlab_subscription is already the Organization's subscription.
        # @!method organization_receiver?(node)
        def_node_matcher :organization_receiver?, <<~PATTERN
          {
            (call _ /(\\A|_)organization\\z/)
            (lvar /(\\A|_)organization\\z/)
            (ivar /(\\A@|_)organization\\z/)
          }
        PATTERN

        # @!method delegated_to_gitlab_subscription?(node)
        def_node_matcher :delegated_to_gitlab_subscription?, <<~PATTERN
          (send nil? :delegate ... (hash <(pair (sym :to) (sym :gitlab_subscription)) ...>))
        PATTERN

        # @!method gitlab_subscription_symbol?(node)
        def_node_matcher :gitlab_subscription_symbol?, '(sym :gitlab_subscription)'

        # @!method gitlab_subscriptions_key?(node)
        def_node_matcher :gitlab_subscriptions_key?, '(pair $(sym :gitlab_subscriptions) hash)'

        def on_send(node)
          case node.method_name
          when :gitlab_subscription
            add_offense(node) unless node.receiver && organization_receiver?(node.receiver)
          when :delegate
            add_offense(node) if delegated_to_gitlab_subscription?(node)
          else
            check_association_arguments(node) if ASSOCIATION_QUERY_METHODS.include?(node.method_name)
            check_sql_arguments(node) if SQL_QUERY_METHODS.include?(node.method_name)
            check_hash_conditions(node) if HASH_CONDITION_METHODS.include?(node.method_name)
          end
        end
        alias_method :on_csend, :on_send

        private

        def check_association_arguments(node)
          node.arguments.each do |argument|
            argument.each_node(:sym) { |sym| add_offense(sym) if gitlab_subscription_symbol?(sym) }
          end
        end

        def check_hash_conditions(node)
          node.arguments.select(&:hash_type?).each do |hash|
            hash.pairs.each { |pair| gitlab_subscriptions_key?(pair) { |key| add_offense(key) } }
          end
        end

        def check_sql_arguments(node)
          # Only a where's first argument is SQL; the rest are bind values.
          sql_arguments = node.method?(:where) ? node.arguments.first(1) : node.arguments

          sql_arguments.select { |argument| argument.type?(:str, :dstr) }.each do |argument|
            argument.each_node(:str) { |str| add_offense(str) if str.value.include?('gitlab_subscriptions') }
          end
        end
      end
    end
  end
end
