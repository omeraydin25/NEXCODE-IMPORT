# frozen_string_literal: true

require 'active_support/core_ext/enumerable'
require 'openssl'

module Keeps
  module Helpers
    # Picks the fewest users who can satisfy every code owner approval rule of a merge request.
    # A rule uses only its available approvers, unless it has too few of them.
    class CodeOwnerApprovers
      # @param rules [Array<Hash>] rules from the approval_state API
      # @param available [#call] takes a username, returns whether that user is available
      # @param seed [String] spreads picks across equally good users, and keeps them stable between runs
      def initialize(rules, available:, seed:)
        @available = available
        @availability = {}
        @seed = seed
        @needs = []
        pools = rules.filter_map { |rule| pool_for(rule) }
        @groups = groups_for(pools)
      end

      # @return [Array<Hash>] the picked users from `eligible_approvers`, with `id` and `username`
      def pick
        # Needs are capped at each rule's pool size, so the largest size always finds a set.
        (0..needs.sum).lazy.filter_map { |size| search(needs, [], size) }.first
      end

      private

      attr_reader :available, :availability, :seed, :needs, :groups

      def pool_for(rule)
        return if rule['approved']

        approved_ids = Array(rule['approved_by']).map { |user| user.fetch('id') }
        need = rule['approvals_required'].to_i - approved_ids.size
        return unless need > 0

        users = Array(rule['eligible_approvers']).reject { |user| approved_ids.include?(user['id']) }
        available_users = users.select { |user| available?(user) }
        pool = available_users.size >= need ? available_users : users
        return if pool.empty?

        needs << [need, pool.size].min
        pool
      end

      # @note Users who can approve the same rules are interchangeable, so the search only branches per group.
      def groups_for(pools)
        rules_by_id = Hash.new { |hash, id| hash[id] = [] }
        users_by_id = {}

        pools.each_with_index do |pool, index|
          pool.each do |user|
            users_by_id[user['id']] = user
            rules_by_id[user['id']] << index
          end
        end

        users_by_id.values
          .group_by { |user| rules_by_id[user['id']] }
          .map { |rule_indexes, users| [rule_indexes, users.sort_by { |user| order(user) }] }
          .sort_by { |rule_indexes, _| -rule_indexes.size }
      end

      # @note Each pick lowers a rule's need by at most one, so a branch that can't meet the largest need stops early.
      #   Picks for the same rule are taken in group order, so no set of groups is tried twice.
      def search(remaining_needs, picked, size, last_rule_index = nil, last_group_index = 0)
        rule_index = remaining_needs.index(&:positive?)
        return picked if rule_index.nil?
        return if size - picked.size < remaining_needs.max

        first_group_index = rule_index == last_rule_index ? last_group_index : 0

        groups.each_with_index.lazy.filter_map do |(rule_indexes, users), group_index|
          next if group_index < first_group_index || rule_indexes.exclude?(rule_index)

          user = users.find { |candidate| picked.exclude?(candidate) }
          next unless user

          next_needs = remaining_needs.each_with_index.map do |need, index|
            rule_indexes.include?(index) ? need - 1 : need
          end
          search(next_needs, picked + [user], size, rule_index, group_index)
        end.first
      end

      def order(user)
        [available?(user) ? 0 : 1, OpenSSL::Digest::SHA256.hexdigest("#{seed}:#{user['username']}")]
      end

      def available?(user)
        availability.fetch(user['username']) do |username|
          availability[username] = available.call(username)
        end
      end
    end
  end
end
