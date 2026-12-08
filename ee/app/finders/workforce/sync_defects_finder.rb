# frozen_string_literal: true

module Workforce
  class SyncDefectsFinder
    # @param group [Group] the tenant, a top-level group
    # @param params [Hash] optional :subject_kind
    def initialize(group, params = {})
      @group = group
      @params = params
    end

    # @return [ActiveRecord::Relation<Workforce::SyncDefect>] ordered by id, for keyset pagination
    def execute
      hierarchy = Hierarchy.find_by_group_id(group.id)
      return SyncDefect.none unless hierarchy

      defects = SyncDefect.in_hierarchy(hierarchy)
      defects = defects.with_subject_kind(params[:subject_kind]) if params[:subject_kind]
      defects.order_by_id
    end

    private

    attr_reader :group, :params
  end
end
