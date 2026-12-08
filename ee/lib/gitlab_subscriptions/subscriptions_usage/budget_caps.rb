# frozen_string_literal: true

module GitlabSubscriptions
  module SubscriptionsUsage
    class BudgetCaps
      include ::Gitlab::Utils::StrongMemoize

      # CustomersDot returns at most this many overrides per page, but computes query cost from the
      # requested size, so a larger page only risks its complexity limit.
      CDOT_MAX_PAGE_SIZE = 20

      UserOverride = Struct.new(
        :entity_id, :cap, :cap_enabled, :daily_cap, :daily_cap_enabled,
        :created_at, :updated_at,
        :declarative_policy_subject,
        keyword_init: true
      )

      # Holds `budget_caps` only to pass `fetch_members` on to it; `BudgetCaps` does the fetching.
      SpendProfile = Struct.new(
        :id, :name, :shared_cap, :shared_cap_enabled, :is_default, :members_count, :shared_credits_used,
        :budget_caps, :declarative_policy_subject,
        keyword_init: true
      ) do
        def self.from_cdot(node, budget_caps:, declarative_policy_subject:)
          new(
            id: node[:id],
            name: node[:name],
            shared_cap: node[:sharedCap],
            shared_cap_enabled: node[:sharedCapEnabled],
            is_default: node[:isDefault],
            members_count: node[:membersCount],
            shared_credits_used: node[:sharedCreditsUsed],
            budget_caps: budget_caps,
            declarative_policy_subject: declarative_policy_subject
          )
        end

        # @note Not `members`, which would override `Struct#members`.
        def fetch_members(**args)
          budget_caps.spend_profile_members(self, **args)
        end
      end

      SpendProfileMember = Struct.new(:entity_id, :declarative_policy_subject, keyword_init: true)

      def initialize(subscription_usage:)
        @subscription_usage = subscription_usage
      end

      def subscription_cap
        subscription_data[:subscriptionCap]
      end

      def subscription_cap_enabled
        subscription_data[:subscriptionCapEnabled]
      end

      def flat_user_cap
        subscription_data[:flatUserCap]
      end

      def flat_user_cap_enabled
        subscription_data[:flatUserCapEnabled]
      end

      def daily_cap
        subscription_data[:dailyCap]
      end

      def daily_cap_enabled
        subscription_data[:dailyCapEnabled]
      end

      def user_overrides(
        user_ids: nil, first: nil, last: nil,
        before: nil, after: nil
      )
        response = client.get_budget_caps(
          entity_ids: entity_ids_for(user_ids), args: page_args(first:, last:, before:, after:)
        )

        unless response[:success]
          Gitlab::ErrorTracking.track_and_raise_for_dev_exception(
            StandardError.new("Failed to fetch user budget cap overrides"),
            response: response
          )

          return empty_page
        end

        overrides = response.dig(:budgetControls, :userBudgetCapOverrides).to_h
        return empty_page if overrides[:nodes].blank?

        paginated_array(overrides) { |node| build_override(node) }
      end

      # @note Returns nil when CustomersDot budget controls are off.
      def spend_profiles
        client.get_spend_profiles[:spendProfiles]&.map { |node| build_spend_profile(node) }
      end
      strong_memoize_attr :spend_profiles

      # @note Pass the `members` field arguments to fetch the members in the same request. Returns nil when no
      #   spend profile has the ID or CustomersDot budget controls are off.
      def spend_profile(id, members: nil)
        node = client.get_spend_profile(id: id, members_request: members && members_request(**members))[:spendProfile]

        build_spend_profile(node) if node
      end

      # @note Calls the same cached client method as `spend_profile`, so members fetched with the spend profile
      #   are not fetched again.
      def spend_profile_members(spend_profile, user_ids: nil, first: nil, last: nil, before: nil, after: nil)
        # The default spend profile covers everyone not in another one, so it has no members to list.
        return empty_page if spend_profile.is_default

        request = members_request(user_ids:, first:, last:, before:, after:)
        data = client.get_spend_profile(id: spend_profile.id, members_request: request).dig(:spendProfile, :members)

        paginated_array(data) do |node|
          SpendProfileMember.new(
            entity_id: node[:entityId], declarative_policy_subject: spend_profile.declarative_policy_subject
          )
        end
      end

      def declarative_policy_subject
        subscription_usage
      end

      # @note Returns the billing group, also on the organization path. Nil for the instance subscription.
      def namespace
        subscription_usage.namespace
      end

      private

      attr_reader :subscription_usage

      def client
        subscription_usage.subscription_usage_client
      end

      def subscription_data
        response = client.get_budget_caps
        return {} unless response[:success]

        response.dig(:budgetControls, :subscription) || {}
      end
      strong_memoize_attr :subscription_data

      def build_spend_profile(node)
        SpendProfile.from_cdot(node, budget_caps: self, declarative_policy_subject: subscription_usage)
      end

      def members_request(user_ids: nil, first: nil, last: nil, before: nil, after: nil)
        { entity_ids: entity_ids_for(user_ids), args: page_args(first:, last:, before:, after:) }
      end

      def entity_ids_for(user_ids)
        user_ids.presence&.map { |gid| gid.model_id.to_s }
      end

      def page_args(first:, last:, before:, after:)
        {
          first: first&.clamp(..CDOT_MAX_PAGE_SIZE),
          last: last&.clamp(..CDOT_MAX_PAGE_SIZE),
          before: before,
          after: after
        }.compact
      end

      def paginated_array(data)
        data = data.to_h
        page_info = data[:pageInfo] || {}

        Gitlab::Graphql::ExternallyPaginatedArray.new(
          page_info[:startCursor],
          page_info[:endCursor],
          *data[:nodes].to_a.map { |node| yield node },
          has_next_page: page_info[:hasNextPage],
          has_previous_page: page_info[:hasPreviousPage]
        )
      end

      def build_override(node)
        UserOverride.new(
          entity_id: node[:entityId],
          cap: node[:cap],
          cap_enabled: node[:capEnabled],
          daily_cap: node[:dailyCap],
          daily_cap_enabled: node[:dailyCapEnabled],
          created_at: node[:createdAt],
          updated_at: node[:updatedAt],
          declarative_policy_subject: subscription_usage
        )
      end

      def empty_page
        Gitlab::Graphql::ExternallyPaginatedArray.new(nil, nil)
      end
    end
  end
end
