# frozen_string_literal: true

module API
  module Entities
    class MergeRequestApprovals < Grape::Entity
      expose :user_has_approved, documentation: { type: 'Boolean' } do |merge_request, options|
        merge_request.approved_by?(options[:current_user])
      end

      expose :user_can_approve, documentation: { type: 'Boolean' } do |merge_request, options|
        merge_request.eligible_for_approval_by?(options[:current_user])
      end

      expose :approved, documentation: { type: 'Boolean' } do |merge_request|
        merge_request.approvals.present?
      end

      # rubocop:disable Style/SymbolProc -- Keep the original FOSS callback; EE replaces this exposure.
      expose :approved_by, using: ::API::Entities::Approvals, documentation: { is_array: true } do |merge_request|
        merge_request.approvals
      end
      # rubocop:enable Style/SymbolProc
    end
  end
end

API::Entities::MergeRequestApprovals.prepend_mod_with('API::Entities::MergeRequestApprovals')
