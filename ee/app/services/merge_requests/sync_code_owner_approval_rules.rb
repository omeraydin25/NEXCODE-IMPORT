# frozen_string_literal: true

module MergeRequests
  class SyncCodeOwnerApprovalRules
    include Gitlab::Utils::StrongMemoize

    AlreadyMergedError = Class.new(StandardError)

    def initialize(merge_request, params = {})
      @merge_request = merge_request
      @previous_diff = params[:previous_diff]
      @expire_unapproved_key = params[:expire_unapproved_key].presence
    end

    def execute
      return already_merged if merge_request.merged?

      if record_synced_diff?
        sync_rules_and_record_diff
      else
        sync_rules
      end

      expire_unapproved_key! if expire_unapproved_key
    end

    private

    attr_reader :merge_request, :previous_diff, :expire_unapproved_key

    # @return [Boolean] whether any rule was written
    def sync_rules
      rules_by_pattern_and_section = existing_rules.index_by { |rule| [rule.name, rule.section] }
      rules_written = false

      matched_rule_ids =
        code_owner_entries.filter_map do |entry|
          rule = rules_by_pattern_and_section.fetch([entry.pattern, entry.section]) do
            rules_written = true
            create_rule(entry)
          end

          # A rule that fails validation, for example a pattern over the name length limit, comes back unsaved.
          # Its join rows would have no rule id.
          if skip_duplicate_approvers? && rule.persisted?
            rules_written |= replace_users(rule, entry.users)
            rules_written |= replace_groups(rule, entry.groups)
          else
            rules_written = true
            rule.users = entry.users
            rule.groups = entry.groups
          end

          rule.role_approvers = entry.roles
          rule.approvals_required = entry.approvals_required

          # Users and groups are written when assigned, so an unchanged rule has nothing to save.
          if rule.changed?
            rules_written = true
            rule.save
          end

          rule.id
        end

      delete_outdated_code_owner_rules(matched_rule_ids) || rules_written
    end

    # @note The recorded diff has to describe the persisted rules, so they are rebuilt only from
    #   entries tied to a known diff, never an older one.
    def sync_rules_and_record_diff
      diff_id = Gitlab::CodeOwners.regular_diff_id_for(merge_request, source_diff)
      return unless diff_id

      # Gitaly reads stay outside the row lock
      code_owner_entries

      CodeOwnerRuleSync.record(merge_request, diff_id) { sync_rules }
    end

    def record_synced_diff?
      CodeOwnerRuleSync.enabled_for?(merge_request.target_project)
    end
    strong_memoize_attr :record_synced_diff?

    def source_diff
      previous_diff || Gitlab::CodeOwners.merge_request_diff_for(merge_request)
    end
    strong_memoize_attr :source_diff

    def existing_rules
      merge_request.approval_rules.matching_pattern(patterns).preload_users_and_groups
    end

    def skip_duplicate_approvers?
      Feature.enabled?(:code_owner_rules_sync_skip_duplicate_approvers, merge_request.target_project)
    end
    strong_memoize_attr :skip_duplicate_approvers?

    # @param rule [ApprovalMergeRequestRule]
    # @param users [Array<User>]
    # @return [Boolean] whether the approvers were written
    def replace_users(rule, users)
      removed = rule.users - users
      added = users - rule.users
      return false if removed.empty? && added.empty?

      rows = added.map do |user|
        { approval_merge_request_rule_id: rule.id, user_id: user.id, project_id: merge_request.target_project_id }
      end

      rule.transaction do
        rule.users.delete(*removed)
        next if rows.empty?

        # A concurrent sync can insert the same user after this one read the rule.
        ApprovalMergeRequestRulesUser.insert_all(rows, unique_by: [:approval_merge_request_rule_id, :user_id])
      end

      rule.users.reset
      true
    end

    # @param rule [ApprovalMergeRequestRule]
    # @param groups [Array<Group>]
    # @return [Boolean] whether the approvers were written
    def replace_groups(rule, groups)
      removed = rule.groups - groups
      added = groups - rule.groups
      return false if removed.empty? && added.empty?

      rows = added.map { |group| { approval_merge_request_rule_id: rule.id, group_id: group.id } }

      rule.transaction do
        rule.groups.delete(*removed)
        next if rows.empty?

        # A concurrent sync can insert the same group after this one read the rule.
        ApprovalRules::ApprovalMergeRequestRulesGroup.insert_all(
          rows, unique_by: [:approval_merge_request_rule_id, :group_id]
        )
      end

      rule.groups.reset
      true
    end

    def create_rule(entry)
      rule = ApprovalMergeRequestRule.find_or_create_code_owner_rule(merge_request, entry)
      return rule if !skip_duplicate_approvers? || rule.persisted?

      # The uniqueness validation fails when another sync created the rule after `first_or_create` missed it.
      # Without its id, delete_outdated_code_owner_rules would delete that rule.
      merge_request.approval_rules.matching_pattern(entry.pattern).detect { |r| r.section == entry.section } || rule
    end

    # @param matched_rule_ids [Array<Integer>]
    # @return [Boolean] whether any rule was deleted
    def delete_outdated_code_owner_rules(matched_rule_ids)
      outdated_rules = merge_request.approval_rules.not_matching_id(matched_rule_ids)

      # Even a DELETE that matches nothing sends the rest of the job's reads to the primary.
      return false if skip_empty_delete? && !outdated_rules.exists?

      outdated_rules.delete_all > 0
    end

    def skip_empty_delete?
      Feature.enabled?(:code_owner_rules_sync_skip_empty_delete, merge_request.target_project)
    end

    def patterns
      @patterns ||= code_owner_entries.map(&:pattern)
    end

    def code_owner_entries
      @code_owner_entries ||= Gitlab::CodeOwners.entries_for_merge_request(
        merge_request,
        merge_request_diff: record_synced_diff? ? source_diff : previous_diff
      )
    end

    def already_merged
      Gitlab::ErrorTracking.track_exception(
        AlreadyMergedError.new('MR already merged before code owner approval rules were synced'),
        merge_request_id: merge_request.id,
        merge_request_iid: merge_request.iid,
        project_id: merge_request.project_id
      )
      nil
    end

    def expire_unapproved_key!
      merge_request.approval_state.expire_unapproved_key!
      GraphqlTriggers.merge_request_merge_status_updated(merge_request)
      GraphqlTriggers.merge_request_approval_state_updated(merge_request)
    end
  end
end
