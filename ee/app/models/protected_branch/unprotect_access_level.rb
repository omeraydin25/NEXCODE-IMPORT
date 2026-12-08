# frozen_string_literal: true

class ProtectedBranch::UnprotectAccessLevel < ApplicationRecord
  # Override `ProtectedBranchAccess::allowed_access_levels` method:
  #
  # UnprotectAccessLevels define rules around who can delete a ProtectedBranch
  # record.
  #
  # Remove NO_ACCESS option for UnprotectAccessLevel to prevent
  # creating ProtectedBranches which can not be unprotected by any user.
  # See: https://gitlab.com/gitlab-org/gitlab/-/issues/345277
  #
  # NOTE: This method must be defined before we `include ProtectedBranchAccess`
  # because the validator is configured at the moment the module is included
  # (see ProtectedRefAccess module):
  #
  #  included do
  #    #...
  #    `validate :access_level, inclusion: { in: { allowed_access_levels`
  #    #                                           ^ method is called here
  #  end
  #
  # If `include` comes before the method defined here, ruby is currently not
  # aware of this method definition so instead calls directly to the
  # allowed_access_levels method defined in the ProtectedRefAccess module.
  def self.allowed_access_levels
    super.excluding(Gitlab::Access::NO_ACCESS)
  end
  include ProtectedBranchAccess

  # An empty list lets everyone with the role unprotect the branch, so a removed user's rule
  # is only deleted when the branch has another rule for someone else.
  scope :with_other_rule_on_branch, -> do
    where(<<~SQL.squish)
      EXISTS (
        SELECT 1 FROM protected_branch_unprotect_access_levels others
        WHERE others.protected_branch_id = protected_branch_unprotect_access_levels.protected_branch_id
        AND others.user_id IS DISTINCT FROM protected_branch_unprotect_access_levels.user_id
      )
    SQL
  end

  # @note Locks the branches first, so two users who are each other's only other rule can't both be
  #   deleted by concurrent removals: the second delete waits and then sees the first one's result.
  def self.delete_all_keeping_last_rule_on_branch
    rules = all

    transaction do
      locked = ::ProtectedBranch.id_in(rules.select(:protected_branch_id)).order(:id).lock('FOR NO KEY UPDATE')
      # Most removed users have no unprotect rules, so stop before the delete.
      next 0 if locked.pluck_primary_key.empty?

      rules.with_other_rule_on_branch.delete_all
    end
  end
end
