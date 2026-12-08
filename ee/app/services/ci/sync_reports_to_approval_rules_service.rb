# frozen_string_literal: true

module Ci
  class SyncReportsToApprovalRulesService < ::BaseService
    def initialize(pipeline)
      @pipeline = pipeline
    end

    def execute
      sync_license_scanning_rules
      sync_coverage_rules
      success
    rescue StandardError => error
      payload = {
        pipeline: pipeline&.to_param,
        source: "#{__FILE__}:#{__LINE__}"
      }

      Gitlab::ExceptionLogFormatter.format!(error, payload)
      log_error(payload)
      error("Failed to update approval rules")
    end

    private

    attr_reader :pipeline

    def sync_license_scanning_rules
      ::Security::SyncLicenseScanningRulesService.execute(pipeline)
    end

    def sync_coverage_rules
      return unless pipeline.complete?

      pipeline.update_builds_coverage
      return unless pipeline.coverage.present?

      clear_coverage_rules_and_publish(merge_requests_approved_coverage)
    end

    def merge_requests_approved_coverage
      pipeline.merge_requests_as_head_pipeline.reject do |merge_request|
        require_coverage_approval?(merge_request)
      end
    end

    def require_coverage_approval?(merge_request)
      threshold = if Feature.enabled?(:coverage_minimum_threshold, merge_request.target_project)
                    coverage_minimum_threshold_for(merge_request)
                  end

      ::Gitlab::Ci::CoverageApprovalCheck.check(
        merge_request: merge_request,
        pipeline: pipeline,
        threshold: threshold
      ).required?
    end

    def coverage_minimum_threshold_for(merge_request)
      merge_request.approval_rules.code_coverage.pick(:coverage_minimum_threshold)
    end

    # @param merge_requests [Array<MergeRequest>]
    # @note Auto-merge listens for this, because its pipeline run can check approvals before this sync lands.
    def clear_coverage_rules_and_publish(merge_requests)
      rules = ApprovalMergeRequestRule.code_coverage.with_approvals_required
        .for_unmerged_merge_requests(merge_requests).to_a
      return if rules.empty?

      ApprovalMergeRequestRule.id_in(rules.map(&:id)).update_all(approvals_required: 0)

      cleared_merge_request_ids = rules.map(&:merge_request_id)
      cleared_merge_requests = merge_requests.select do |merge_request|
        merge_request.open? && cleared_merge_request_ids.include?(merge_request.id)
      end
      return if cleared_merge_requests.empty?

      delete_approval_check_caches(cleared_merge_requests)

      # Projects are already loaded, one copy per merge request, so preload on them directly.
      ActiveRecord::Associations::Preloader.new(
        records: cleared_merge_requests.map(&:target_project), associations: :organization
      ).call

      ::Gitlab::EventStore.publish_group(cleared_merge_requests.map do |merge_request|
        ::MergeRequests::CoverageCheckPassedCloudEvent.build(merge_request: merge_request)
      end)
    end

    # @param merge_requests [Array<MergeRequest>]
    # @return [void]
    # @note A cached "not approved" result makes the event's merge train auto-merge abort,
    #   unless add_to_merge_train_skip_availability_check is on.
    def delete_approval_check_caches(merge_requests)
      merge_requests.each do |merge_request|
        next if Feature.enabled?(:add_to_merge_train_skip_availability_check, merge_request.target_project)

        merge_request.delete_approval_mergeability_cache
      end

      nil
    rescue ::Redis::BaseError, ::RedisClient::Error => e
      # The rule is already cleared, so no later sync would publish the event.
      Gitlab::ErrorTracking.track_exception(e, pipeline_id: pipeline.id)

      nil
    end
  end
end
