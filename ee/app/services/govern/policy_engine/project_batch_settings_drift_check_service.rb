# frozen_string_literal: true

module Govern
  module PolicyEngine
    # The drift check of one batch of projects. An error in one project does
    # not stop the batch.
    class ProjectBatchSettingsDriftCheckService
      include EvaluationErrorHandling
      include Gitlab::Loggable

      TRIGGER = ::Gitlab::PolicyStore::Triggers::PROJECT_SETTINGS_DRIFT_CHECKED
      EVENT_NAME = 'govern_scan_evaluation'
      NOT_EVALUATED_EVENT_NAME = 'govern_drift_check_batch_not_evaluated'

      # @param organization [Organizations::Organization]
      # @param project_ids [Array<Integer>]
      # @param govern_policy_id [Integer, nil] when set, only the actions of that policy run
      def initialize(organization:, project_ids:, govern_policy_id: nil)
        @organization = organization
        @project_ids = project_ids
        @govern_policy_id = govern_policy_id
      end

      # @return [ServiceResponse] with payload[:failed_project_ids], the projects that failed
      #   with a temporary error, and payload[:project_count]
      # @raise [PolicyStoreUnavailableError] when the policy store fails
      def execute
        projects = batch_projects.to_a
        policy_set = projects.any? && load_policies(projects)
        failed_ids = policy_set ? evaluate(projects, policy_set) : []

        ServiceResponse.success(payload: { failed_project_ids: failed_ids, project_count: projects.size })
      end

      private

      attr_reader :organization, :project_ids, :govern_policy_id

      # rubocop:disable CodeReuse/ActiveRecord -- the preload list belongs to the context builder
      def batch_projects
        ::Project.in_organization(organization).id_in(project_ids)
          .preload(*ProjectSettingsContext::PRELOAD_ASSOCIATIONS, :route)
      end
      # rubocop:enable CodeReuse/ActiveRecord

      # @return [BatchPolicySet, false] false when the policies cannot be read and a retry would not help
      def load_policies(projects)
        policy_set = BatchPolicySet.new(organization: organization, projects: projects)

        loaded = handle_policy_read_failures(organization_id: organization.id, govern_policy_id: govern_policy_id) do
          policy_set.load_policies(TRIGGER)
        end
        log_batch_not_evaluated(projects) unless loaded

        loaded
      end

      # @return [Array<Integer>] the ids of the projects to retry
      def evaluate(projects, policy_set)
        actor = EvaluationActor.for(organization.id)

        projects.filter_map do |project|
          next unless policy_set.applies_to?(project: project, trigger: TRIGGER)

          handle_evaluation_failures(govern_policy_id: govern_policy_id, subject_id: project.id) do
            result = evaluate_with_engine!(
              subject: project, actor: actor, trigger: TRIGGER, dispatch_if: dispatch_if, policy_set: policy_set
            )

            log_evaluation(project, result)
          end

          nil
        rescue *RETRIABLE_ERRORS
          project.id
        end
      end

      def dispatch_if
        return unless govern_policy_id

        ->(decision, _policy) { decision[:policy_id] == govern_policy_id }
      end

      # @note The job still succeeds, so this event is the signal that the batch went unchecked.
      def log_batch_not_evaluated(projects)
        Gitlab::AppJsonLogger.error(build_structured_payload_labkit(
          event: NOT_EVALUATED_EVENT_NAME,
          feature_category: :security_policy_management,
          trigger: TRIGGER,
          govern_policy_id: govern_policy_id,
          Labkit::Fields::GL_ORGANIZATION_ID => organization.id,
          project_count: projects.size
        ))
      end

      def log_evaluation(project, result)
        Gitlab::AppJsonLogger.info(build_structured_payload_labkit(
          event: EVENT_NAME,
          feature_category: :security_policy_management,
          trigger: TRIGGER,
          govern_policy_id: govern_policy_id,
          Labkit::Fields::GL_PROJECT_ID => project.id,
          verdict: result.verdict,
          decisions_count: result.decisions.size
        ))
      end
    end
  end
end
