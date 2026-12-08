# frozen_string_literal: true

module Workforce
  module IdentityMatching
    # Links people from an HR source to GitLab users of the tenant. Strategies only propose users; the
    # matcher keeps users that belong to the tenant and links each user to one person, so no strategy
    # can skip those rules.
    class Matcher
      # @return [Array<#call>]
      def self.default_strategies
        [ConfirmedEmailStrategy.new]
      end

      # @param root_group [Group] the tenant
      # @param strategies [Array<#call>] each takes people and the tenant's users, and returns
      #   `{ external_xid => user_id }`
      def initialize(root_group, strategies: self.class.default_strategies)
        @root_group = root_group
        @strategies = strategies
      end

      # @param people [Array<Workforce::Sync::Normalizer::Person>]
      # @return [Array(Hash{String => Integer}, Array<Hash>)] the user ID of each matched person, and a
      #   defect for each person who lost a user to another person
      def call(people)
        tenant_users = TenantUsers.new(root_group)

        matches = strategies.each_with_object({}) do |strategy, found|
          pending = people.reject { |person| found.key?(person.external_xid) }
          candidates = strategy.call(pending, tenant_users).slice(*pending.map(&:external_xid))
          found.merge!(candidates.select { |_, user_id| tenant_users.user_ids.include?(user_id) })
        end

        resolve_conflicts(matches, people)
      end

      private

      attr_reader :root_group, :strategies

      # @note A user links to one person per tenant. The highest worker identifier wins, so repeated
      #   runs link the same person.
      # @param matches [Hash{String => Integer}]
      # @param people [Array<Workforce::Sync::Normalizer::Person>]
      # @return [Array(Hash{String => Integer}, Array<Hash>)]
      def resolve_conflicts(matches, people)
        row_numbers = people.to_h { |person| [person.external_xid, person.row_number] }
        losers = matches.group_by { |_, user_id| user_id }.values.flat_map do |claims|
          xids = claims.map(&:first)
          xids - [Workforce::Sync::ExternalIds.highest(xids)]
        end

        defects = losers.map do |xid|
          { subject_kind: :person, reason: :duplicate_email, row_number: row_numbers[xid], external_xid: xid }
        end

        [matches.except(*losers), defects]
      end
    end
  end
end
