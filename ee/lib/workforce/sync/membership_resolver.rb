# frozen_string_literal: true

module Workforce
  module Sync
    # Links each person kept from a snapshot to the workforce unit their row names, in memory, before
    # anything is written. A person whose unit is missing or unknown keeps no membership, with a defect.
    class MembershipResolver
      # @param people [Array<Workforce::Sync::Normalizer::Person>]
      # @param unit_xids [Set<String>] the external identifiers of the units kept from the same snapshot
      # @return [Array(Hash{String => String}, Array<Hash>)] person external_xid => unit external_xid, and defects
      def self.call(people, unit_xids:)
        defects = []

        memberships = people.each_with_object({}) do |person, result|
          unit_xid = person.supervisory_org_xid
          locator = { row_number: person.row_number, external_xid: person.external_xid }

          if unit_xid.nil?
            defects << { subject_kind: :membership, reason: :missing_unit, **locator }
          elsif unit_xids.include?(unit_xid)
            result[person.external_xid] = unit_xid
          else
            defects << {
              subject_kind: :membership, reason: :unit_not_found, related_xid: RowRules.related_xid(unit_xid), **locator
            }
          end
        end

        [memberships, defects]
      end
    end
  end
end
