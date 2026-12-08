# frozen_string_literal: true

module Workforce
  # A report row that the latest sync left out of the hierarchy or kept degraded. Defects live in
  # their own table and no hierarchy read joins it. A defect never holds an email or a name.
  class SyncDefect < ApplicationRecord
    include Workforce::HierarchyScoped

    self.table_name = 'workforce_hierarchy_sync_defects'

    belongs_to :hierarchy, class_name: 'Workforce::Hierarchy', foreign_key: :workforce_hierarchy_id,
      inverse_of: false, optional: false

    enum :subject_kind, { person: 0, workforce_unit: 1, membership: 2 }, prefix: true
    # An open set: append new reasons, and never change a stored integer.
    enum :reason, {
      missing_identifier: 0,
      duplicate_identifier: 1,
      duplicate_email: 2,
      missing_name: 3,
      value_too_long: 4,
      parent_not_found: 5,
      parent_cycle: 6,
      manager_not_found: 7,
      missing_unit: 8,
      unit_not_found: 9
    }, prefix: true

    INSERTED_ATTRIBUTES = %i[subject_kind reason row_number external_xid related_xid].freeze

    validates :subject_kind, :reason, presence: true
    validates :external_xid, :related_xid, length: { maximum: 255 }
    validates :row_number, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
    validates :row_number, presence: true, unless: :external_xid?

    scope :with_subject_kind, ->(subject_kind) { where(subject_kind: subject_kind) }
    scope :order_by_id, -> { order(id: :asc) }

    # @note Called when a sync run starts, so a run in progress shows no defects.
    # @param hierarchy [Workforce::Hierarchy]
    # @return [void]
    def self.delete_for_hierarchy(hierarchy)
      batch_size = BatchDeleteDependentAssociations::DEPENDENT_ASSOCIATIONS_BATCH_SIZE

      loop do
        break if in_hierarchy(hierarchy).limit(batch_size).delete_all < batch_size
      end

      nil
    end

    # @note Called when a sync run finishes. Validations are skipped, and the table constraints apply.
    # @param hierarchy [Workforce::Hierarchy]
    # @param defects [Enumerable<#to_h>] each with subject_kind, reason, row_number, external_xid and related_xid
    # @return [void]
    def self.insert_for_hierarchy(hierarchy, defects)
      # insert_all bypasses populate_sharding_key, so the sharding key is set here.
      tenant = { workforce_hierarchy_id: hierarchy.id, group_id: hierarchy.group_id,
                 organization_id: hierarchy.organization_id, created_at: Time.current }

      defects.each_slice(BatchDeleteDependentAssociations::DEPENDENT_ASSOCIATIONS_BATCH_SIZE) do |slice|
        # insert_all needs the same keys in every row, and a defect can leave out the ones it has no value for.
        rows = slice.map do |defect|
          attributes = defect.to_h
          INSERTED_ATTRIBUTES.index_with { |name| attributes[name] }.merge(tenant)
        end

        insert_all!(rows, returning: false)
      end

      nil
    end
  end
end
