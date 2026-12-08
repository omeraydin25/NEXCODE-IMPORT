# frozen_string_literal: true

module MembersDestroyer
  class CleanUpGroupProtectedBranchRulesWorker
    include ApplicationWorker

    data_consistency :always
    feature_category :groups_and_projects
    idempotent!

    BATCH_SIZE = 1_000
    ACCESS_LEVEL_CLASSES = [
      ::ProtectedBranch::MergeAccessLevel,
      ::ProtectedBranch::PushAccessLevel,
      ::ProtectedBranch::UnprotectAccessLevel
    ].freeze

    attr_reader :group, :user

    def perform(group_id, user_id)
      @group = ::Group.find_by_id(group_id)
      @user = ::User.find_by_id(user_id)

      return if user.nil? || group.nil?

      destroy_protected_branches_access
    end

    # @note Starts from the user's rules rather than the group's projects, so the number of queries
    #   does not grow with the size of the group.
    def destroy_protected_branches_access
      ACCESS_LEVEL_CLASSES.each do |access_level_class|
        access_level_class.by_user(user).each_batch(of: BATCH_SIZE) do |access_levels|
          project_ids = project_ids_without_access(access_levels)
          next if project_ids.empty?

          rules = access_levels.where(protected_branch_project_id: project_ids) # rubocop: disable CodeReuse/ActiveRecord -- limits the batch to projects the user can no longer access
          if access_level_class == ::ProtectedBranch::UnprotectAccessLevel
            rules.delete_all_keeping_last_rule_on_branch
          else
            rules.delete_all
          end
        end
      end
    end

    private

    def project_ids_without_access(access_levels)
      rule_project_ids = access_levels.distinct.pluck(:protected_branch_project_id).compact # rubocop: disable CodeReuse/ActiveRecord -- the projects of the user's rules in this batch
      return [] if rule_project_ids.empty?

      project_ids = Project.for_group_and_its_subgroups(group).id_in(rule_project_ids).pluck_primary_key
      return [] if project_ids.empty?

      max_access = user.max_member_access_for_project_ids(project_ids)
      project_ids.select { |project_id| max_access[project_id] < Gitlab::Access::GUEST }
    end
  end
end
