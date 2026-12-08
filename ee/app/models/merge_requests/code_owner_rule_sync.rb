# frozen_string_literal: true

module MergeRequests
  # Records the regular diff a merge request's code owner rules were last built from.
  class CodeOwnerRuleSync < ApplicationRecord
    self.table_name = 'merge_request_code_owner_rule_syncs'
    self.primary_key = :merge_request_id

    belongs_to :merge_request, optional: false, inverse_of: :code_owner_rule_sync

    validates :project_id, presence: true

    scope :for_project, ->(project_id) { where(project_id: project_id) }

    populate_sharding_key :project_id, source: :merge_request, field: :target_project_id

    # @param project [Project] the merge request's target project
    # @return [Boolean]
    def self.enabled_for?(project)
      ::Feature.enabled?(:record_code_owner_rule_syncs, project) &&
        project.licensed_feature_available?(:code_owners)
    end

    # @note The row is created by the first sync that records a diff.
    # @return [CodeOwnerRuleSync, nil] nil when a merge or close deleted the row after another sync
    #   created it
    def self.lock_for!(merge_request)
      lock.find_by(merge_request_id: merge_request.id) || begin
        insert({ merge_request_id: merge_request.id, project_id: merge_request.target_project_id })

        lock.find_by(merge_request_id: merge_request.id)
      end
    end

    # @note Yields under the row lock, so a sync for an older diff can't overwrite rules built
    #   from a newer one. Only rule writes keep the rest of the job on the primary: jobs
    #   enqueued after the sync, like AutoAssignReviewersWorker, read the rules but not the row.
    # @param merge_request [MergeRequest]
    # @param diff_id [Integer] the regular diff the rules are rebuilt from
    # @yieldreturn [Boolean] whether the block wrote a rule
    # @return [void]
    def self.record(merge_request, diff_id, &rebuild)
      session = ::Gitlab::Database::LoadBalancing::SessionMap.current(load_balancer)

      rules_written = session.without_sticky_writes do
        # Reads under the lock have to see the locked state
        session.use_primary(write_fallback: false) { lock_and_rebuild(merge_request, diff_id, &rebuild) }
      end

      session.use_primary! if rules_written
      nil
    end

    # @note Merged and closed merge requests never sync code owner rules again, so the row is
    #   only kept in the log.
    def self.delete_for(merge_request)
      return unless enabled_for?(merge_request.target_project)

      rule_sync = find_by(merge_request_id: merge_request.id)
      return unless rule_sync

      rule_sync.delete

      ::Gitlab::AppJsonLogger.info(
        message: 'Deleted code owner rule sync',
        merge_request_id: merge_request.id,
        merge_request_state: merge_request.state,
        Labkit::Fields::GL_PROJECT_ID => merge_request.target_project_id,
        merge_request_diff_id: rule_sync.merge_request_diff_id,
        code_owner_rules_synced_at: rule_sync.updated_at.iso8601
      )
    end

    def ahead_of?(diff_id)
      merge_request_diff_id.present? && merge_request_diff_id > diff_id
    end

    # @param merge_request [MergeRequest]
    # @param diff_id [Integer]
    # @return [Boolean] whether the block wrote a rule
    def self.lock_and_rebuild(merge_request, diff_id)
      transaction do
        rule_sync = lock_for!(merge_request)
        next false if rule_sync.nil? || rule_sync.ahead_of?(diff_id)

        rules_written = yield

        if rules_written || rule_sync.merge_request_diff_id != diff_id
          # Not update!: validating belongs_to would load the merge request again
          rule_sync.update_columns(merge_request_diff_id: diff_id, updated_at: Time.current)
        end

        rules_written
      end
    end
    private_class_method :lock_and_rebuild
  end
end
