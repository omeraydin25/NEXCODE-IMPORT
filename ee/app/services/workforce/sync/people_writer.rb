# frozen_string_literal: true

module Workforce
  module Sync
    # Writes the people of a sync run in bounded batches, with no transaction around them. A run that
    # stops partway leaves valid rows, and the next run converges because unchanged rows are skipped.
    #
    # The write is two steps, so the units and memberships of https://gitlab.com/gitlab-org/gitlab/-/work_items/638004
    # can run between them: every upsert step first, then every remove step in reverse order.
    class PeopleWriter
      include Gitlab::Utils::StrongMemoize

      BATCH_SIZE = Workforce::SyncWritable::SYNC_BATCH_SIZE

      # @param hierarchy [Workforce::Hierarchy]
      # @param people [Array<Workforce::Sync::Normalizer::Person>]
      # @param matches [Hash{String => Integer}] `external_xid => user_id`
      def initialize(hierarchy, people, matches)
        @hierarchy = hierarchy
        @people = people
        @matches = matches
      end

      # @note Changed links are cleared before any upsert, because a user links to one person per tenant
      #   and a link can move to another person in the same run.
      # @return [Hash{Symbol => Integer}] people_joined and people_changed
      def upsert
        unlink_ids.each_slice(BATCH_SIZE) { |ids| Workforce::Person.unlink_users(hierarchy, ids) }
        changed_rows.each_slice(BATCH_SIZE) do |rows|
          person_ids.merge!(Workforce::Person.upsert_changed(hierarchy, rows))
        end

        joined = changed_rows.count { |row| !current.key?(row[:external_xid]) }
        { people_joined: joined, people_changed: changed_rows.size - joined }
      end

      # @return [Hash{Symbol => Integer}] people_left
      def remove
        leaver_ids.each_slice(BATCH_SIZE) { |ids| Workforce::Person.delete_ids(hierarchy, ids) }

        { people_left: leaver_ids.size }
      end

      # @return [Hash{String => Integer}] `external_xid => id` of every stored person, leavers included, once
      #   upsert ran
      def person_ids
        current.transform_values(&:first)
      end
      strong_memoize_attr :person_ids

      private

      attr_reader :hierarchy, :people, :matches

      # @note Read once, before the first write, so both steps work from the same state.
      def current
        Workforce::Person.sync_state(hierarchy)
      end
      strong_memoize_attr :current

      # @return [Hash{String => Integer, nil}] `external_xid => user_id`
      def desired
        people.to_h { |person| [person.external_xid, matches[person.external_xid]] }
      end
      strong_memoize_attr :desired

      # @return [Array<Integer>] people whose user is about to change or who are leaving
      def unlink_ids
        current.filter_map { |xid, (id, user_id)| id if user_id && desired[xid] != user_id }
      end

      # @return [Array<Hash>] new people and people whose user changed
      def changed_rows
        desired.reject { |xid, user_id| current.key?(xid) && current[xid].last == user_id }.map do |xid, user_id|
          { external_xid: xid, user_id: user_id }
        end
      end
      strong_memoize_attr :changed_rows

      # @return [Array<Integer>]
      def leaver_ids
        current.filter_map { |xid, (id, *)| id unless desired.key?(xid) }
      end
      strong_memoize_attr :leaver_ids
    end
  end
end
