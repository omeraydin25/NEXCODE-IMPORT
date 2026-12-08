# frozen_string_literal: true

module Security
  class ApprovalPolicyMergeRequestBypassEvent < ApplicationRecord
    self.table_name = 'approval_policy_merge_request_bypass_events'

    belongs_to :project
    belongs_to :security_policy, class_name: 'Security::Policy'
    belongs_to :merge_request
    belongs_to :merge_request_diff, optional: true
    belongs_to :user, optional: true

    validates :reason, presence: true, length: { maximum: 1024 }
    validates :project_id, uniqueness: { scope: [:merge_request_id, :security_policy_id] }

    # Automatic bypasses are recorded against a merge request diff; manual bypasses are not.
    scope :automatic, -> { where.not(merge_request_diff_id: nil) }
    scope :for_security_policies, ->(security_policy_ids) { where(security_policy_id: security_policy_ids) }
    scope :not_for_merge_request_diff, ->(merge_request_diff_id) do
      where.not(merge_request_diff_id: merge_request_diff_id)
    end

    # @return [Array<Array(Integer, Integer, nil)>] the security policy and merge request diff IDs of each event
    def self.pluck_policy_and_diff_ids
      limit(MAX_PLUCK).pluck(:security_policy_id, :merge_request_diff_id)
    end

    def automatic?
      merge_request_diff_id.present?
    end

    # @note An automatic bypass only covers the diff it was recorded for, so a push makes it stale
    #   until it is moved to the new diff or reverted.
    def applies_to?(merge_request)
      !automatic? || merge_request_diff_id == merge_request.latest_merge_request_diff_id
    end
  end
end
