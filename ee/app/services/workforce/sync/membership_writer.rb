# frozen_string_literal: true

module Workforce
  module Sync
    # Writes the unit memberships of a sync run in bounded batches, with no transaction around them, like
    # PeopleWriter. A person has at most one membership per unit type, so a person moving unit is one update.
    class MembershipWriter
      include Gitlab::Utils::StrongMemoize

      BATCH_SIZE = Workforce::SyncWritable::SYNC_BATCH_SIZE

      # @param hierarchy [Workforce::Hierarchy]
      # @param unit_type [String]
      # @param memberships [Hash{String => String}] person external_xid => unit external_xid
      # @param person_ids [Hash{String => Integer}] person external_xid => id of every stored person, after the
      #   people are written
      # @param unit_ids [Hash{String => Integer}] unit external_xid => id, after the units are written
      def initialize(hierarchy, unit_type, memberships, person_ids:, unit_ids:)
        @hierarchy = hierarchy
        @unit_type = unit_type
        @memberships = memberships
        @person_ids = person_ids
        @unit_ids = unit_ids
      end

      # @return [Hash{Symbol => Integer}] memberships_joined and memberships_changed
      def upsert
        changed_rows.each_slice(BATCH_SIZE) do |rows|
          Workforce::UnitMembership.upsert_changed(hierarchy, unit_type, rows)
        end

        joined = changed_rows.count { |row| !current.key?(row[:workforce_person_id]) }
        { memberships_joined: joined, memberships_changed: changed_rows.size - joined }
      end

      # @note Runs before people and units are removed, so their foreign keys cascade to nothing.
      # @return [Hash{Symbol => Integer}] memberships_left
      def remove
        leaver_ids.each_slice(BATCH_SIZE) { |ids| Workforce::UnitMembership.delete_ids(hierarchy, ids) }

        { memberships_left: leaver_ids.size }
      end

      private

      attr_reader :hierarchy, :unit_type, :memberships, :person_ids, :unit_ids

      # @note Read once, before the first write, so both steps work from the same state.
      def current
        Workforce::UnitMembership.sync_state(hierarchy, unit_type, person_ids.values)
      end
      strong_memoize_attr :current

      def desired
        memberships.to_h { |person_xid, unit_xid| [person_ids.fetch(person_xid), unit_ids.fetch(unit_xid)] }
      end
      strong_memoize_attr :desired

      def changed_rows
        desired.reject { |person_id, unit_id| current[person_id]&.last == unit_id }.map do |person_id, unit_id|
          { workforce_person_id: person_id, workforce_unit_id: unit_id }
        end
      end
      strong_memoize_attr :changed_rows

      def leaver_ids
        current.filter_map { |person_id, (id, _)| id unless desired.key?(person_id) }
      end
      strong_memoize_attr :leaver_ids
    end
  end
end
