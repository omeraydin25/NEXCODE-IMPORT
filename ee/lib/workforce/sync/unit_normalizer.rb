# frozen_string_literal: true

module Workforce
  module Sync
    # Applies the hierarchy's rules to the workforce unit rows of a source, in memory, before anything
    # is written. Units that can't be kept are left out, and units whose parent can't be trusted become
    # roots, with a defect for each.
    class UnitNormalizer
      include RowRules

      REPORT = :workforce_units
      SUBJECT_KIND = :workforce_unit

      # depth is 0 for a root, so writing in depth order puts every parent before its children.
      Unit = Struct.new(:row_number, :external_xid, :name, :parent_xid, :manager_xid, :depth, keyword_init: true)

      # @param rows [Array<#row_number, #external_id, #name, #parent_external_id, #manager_external_ids>] the
      #   workforce unit rows of a source, such as Workforce::Sources::UnitRow
      # @param person_xids [Set<String>] the external identifiers of the people kept from the same snapshot
      # @return [Array(Array<Unit>, Array<Hash>)] units ordered root to leaf
      # @raise [Workforce::Sync::ReportInvalid]
      def self.call(rows, person_xids:)
        new(rows, person_xids).call
      end

      # @param rows [Enumerable]
      # @param person_xids [Set<String>]
      def initialize(rows, person_xids)
        # A source returns its rows lazily, and the rows are read twice.
        @rows = rows.to_a
        @person_xids = person_xids
        @defects = []
      end

      # @return [Array(Array<Unit>, Array<Hash>)]
      # @raise [Workforce::Sync::ReportInvalid]
      def call
        duplicates = duplicate_xids(rows)
        units = rows.filter_map { |row| unit(row, duplicates) }.index_by(&:external_xid)

        detach_unknown_parents(units)
        detach_cycles(units)

        [ordered(units), defects]
      end

      private

      attr_reader :rows, :person_xids, :defects

      # @param row [#row_number, #external_id, #name, #parent_external_id, #manager_external_ids]
      # @param duplicates [Set<String>]
      # @return [Unit, nil]
      def unit(row, duplicates)
        locator = locate(row, duplicates)
        return unless locator
        # The name is required in the store, so a unit without a usable one can't be kept.
        return defect(:missing_name, **locator) if row.name.nil?
        return defect(:value_too_long, **locator) if row.name.length > MAX_LENGTH

        Unit.new(**locator, name: row.name, parent_xid: row.parent_external_id, manager_xid: manager(row, locator))
      end

      # @note Several managers resolve to the lowest identifier among the snapshot's people, so repeated
      #   runs choose the same one. No manager is a valid state; managers who are all outside the snapshot's
      #   people are a defect.
      # @param row [#manager_external_ids]
      # @param locator [Hash] row_number and external_xid of the unit
      # @return [String, nil]
      def manager(row, locator)
        manager_xids = row.manager_external_ids
        return if manager_xids.empty?

        ExternalIds.lowest(manager_xids.select { |xid| person_xids.include?(xid) }) ||
          defect(:manager_not_found, **locator)
      end

      # @param units [Hash{String => Unit}]
      # @return [void]
      def detach_unknown_parents(units)
        units.each_value do |unit|
          next if unit.parent_xid.nil? || units.key?(unit.parent_xid)

          detach(unit, :parent_not_found, related_xid: RowRules.related_xid(unit.parent_xid))
        end
      end

      # @note A unit whose parent is part of a cycle becomes a root: the cycle's own units, and the units
      #   directly below the cycle. Units further down keep their parent.
      # @param units [Hash{String => Unit}]
      # @return [void]
      def detach_cycles(units)
        cyclic = cyclic_xids(units)

        units.each_value { |unit| detach(unit, :parent_cycle) if cyclic.include?(unit.parent_xid) }
      end

      # @note Every unit has at most one parent, so a walk up from any unit either reaches a root or
      #   enters exactly one cycle. Each unit is visited once.
      # @param units [Hash{String => Unit}]
      # @return [Set<String>]
      def cyclic_xids(units)
        state = {}
        cyclic = Set.new

        units.each_key do |start|
          path = []
          xid = start

          while xid && !state.key?(xid)
            state[xid] = :visiting
            path << xid
            xid = units[xid].parent_xid
          end

          cyclic.merge(path.drop(path.index(xid))) if xid && state[xid] == :visiting
          path.each { |visited| state[visited] = :done }
        end

        cyclic
      end

      # @param units [Hash{String => Unit}] a forest
      # @return [Array<Unit>]
      def ordered(units)
        level, nested = units.values.partition { |unit| unit.parent_xid.nil? }
        children = nested.group_by(&:parent_xid)
        result = []
        depth = 0

        until level.empty?
          level.each { |unit| unit.depth = depth }
          result.concat(level)
          level = level.flat_map { |unit| children.fetch(unit.external_xid, []) }
          depth += 1
        end

        result
      end

      # @param unit [Unit]
      # @param reason [Symbol]
      # @param related [Hash] related_xid, when the defect names another unit
      # @return [void]
      def detach(unit, reason, **related)
        unit.parent_xid = nil
        defect(reason, row_number: unit.row_number, external_xid: unit.external_xid, **related)
      end
    end
  end
end
