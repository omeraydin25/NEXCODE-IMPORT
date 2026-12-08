# frozen_string_literal: true

module Security
  module Configuration
    class SetGroupSecretPushProtectionService < SetProjectSecuritySettingBaseService
      include Gitlab::Utils::StrongMemoize

      # The audit message persists and streams, so the project lists it
      # names stay bounded however many projects a policy withholds.
      AUDIT_PROJECTS_LIMIT = 20

      private

      def subject_project_ids
        group_project_ids = all_project_ids
        @filtered_out_projects_ids += @excluded_projects_ids & group_project_ids
        group_project_ids - @filtered_out_projects_ids
      end

      def all_project_ids
        Gitlab::Database::NamespaceProjectIdsEachBatch.new(
          group_id: @subject.id
        ).execute
      end

      # @note A refused or undecided project keeps its value; the rest of the
      #   batch proceeds. An undecided verdict is a tracked engine fault, and
      #   retrying this long-running run costs more than re-applying the toggle.
      def withheld_project_ids(changing_project_ids)
        return [] unless settings_gate_applicable?

        # rubocop:disable CodeReuse/ActiveRecord -- preloads the gate's per-project context associations,
        #   plus the route (full_path) and organization settings (enabled?) the gate reads outside that list
        projects = Project.id_in(changing_project_ids)
          .preload(*::Govern::PolicyEngine::ProjectSettingsContext::PRELOAD_ASSOCIATIONS,
            :route, { organization: :settings })
        # rubocop:enable CodeReuse/ActiveRecord

        # One store read per batch; a failed read surfaces per evaluated
        # project through the gate, as undecided.
        policy_set = ::Govern::PolicyEngine::BatchPolicySet.new(
          organization: @subject.organization, projects: projects)

        projects.filter_map do |project|
          next unless policy_set.applies_to?(project: project, trigger: gate_trigger)

          verdict = settings_gate_verdict(project, policy_set)

          if verdict.refused?
            policy_refused_projects_ids << project.id
            project.id
          elsif verdict.undecided?
            undecided_projects_ids << project.id
            project.id
          end
        end
      end

      # @note A raise from the gate must not abort the run: the faulting
      #   project counts as undecided and the rest of the group proceeds.
      def settings_gate_verdict(project, policy_set)
        ::Govern::PolicyEngine::SettingsChangeGate
          .for_project(project: project, actor: @current_user, policy_set: policy_set,
            params: { secret_push_protection_enabled: @enable ||
              ::Govern::PolicyEngine::ProjectSettingsContext.secret_push_profile_attached?(project) })
          .execute
      rescue StandardError => e
        ::Gitlab::ErrorTracking.track_exception(e, subject_id: project.id)

        ::Govern::PolicyEngine::SettingsChangeGate::Verdict.new(refusals: [], warnings: [], undecided: true)
      end

      # @note One check per run: without an active settings policy the gate
      #   cannot refuse anything, so the bulk path skips the evaluations.
      def settings_gate_applicable?
        experiment_active? && active_settings_policies_exist?
      end
      strong_memoize_attr :settings_gate_applicable?

      def experiment_active?
        @subject.organization.policy_store_experiment_active? || @subject.policy_store_experiment_active?
      end

      def active_settings_policies_exist?
        ::Gitlab::PolicyStore.list(
          organization_id: @subject.organization_id,
          trigger_type: gate_trigger,
          lifecycle_state: ::Gitlab::PolicyStore::Ports::PolicyRepository::DEFAULT_LIFECYCLE_STATE,
          per_page: 1
        ).items.any?
      end

      def gate_trigger
        ::Govern::PolicyEngine::SettingsChangeGate::TRIGGER
      end

      def policy_refused_projects_ids
        @policy_refused_projects_ids ||= []
      end

      def undecided_projects_ids
        @undecided_projects_ids ||= []
      end

      # @note A run that only refused or failed to evaluate projects still has
      #   to leave a trace the group owner can find.
      def audit?
        super || policy_refused_projects_ids.present? || undecided_projects_ids.present?
      end

      def audit
        return unless @subject.is_a?(Group)

        message = build_group_message

        audit_context = build_audit_context(
          name: 'group_secret_push_protection_updated',
          message: message
        )

        ::Gitlab::Audit::Auditor.audit(audit_context)
      end

      def setting_key
        :secret_push_protection_enabled
      end

      def project_full_paths(project_ids)
        # rubocop:disable CodeReuse/ActiveRecord -- the route preload keeps full_path from loading rows per project
        Project.id_in(project_ids).select(:id, :namespace_id, :path).preload(:route).map(&:full_path).sort
        # rubocop:enable CodeReuse/ActiveRecord
      end

      def audited_project_paths(project_ids)
        return '' unless project_ids.present?

        listed = project_full_paths(project_ids.first(AUDIT_PROJECTS_LIMIT)).join(', ')
        overflow = project_ids.size - AUDIT_PROJECTS_LIMIT
        return listed unless overflow > 0

        "#{listed} and #{overflow} more #{'project'.pluralize(overflow)}"
      end

      def build_group_message
        message = base_group_message

        excluded_paths = audited_project_paths(@filtered_out_projects_ids)

        # An "except for" suffix on the "has not been changed" message would
        # wrongly imply the excluded projects were changed.
        message += " except for #{excluded_paths}" if @updated_project_ids.present? && excluded_paths.present?

        clauses = withheld_clauses
        return message if clauses.empty?

        "#{message}.#{clauses}"
      end

      def base_group_message
        if @updated_project_ids.present?
          "Secret push protection has been #{@enable ? 'enabled' : 'disabled'} for group #{@subject.name} and \
all of its inherited groups/projects"
        else
          "Secret push protection has not been changed for group #{@subject.name}"
        end
      end

      def withheld_clauses
        clauses = +''

        if policy_refused_projects_ids.present?
          clauses << " Settings policies kept the previous value on " \
            "#{audited_project_paths(policy_refused_projects_ids)}."
        end

        if undecided_projects_ids.present?
          clauses << " Settings policies could not be evaluated for " \
            "#{audited_project_paths(undecided_projects_ids)}, which kept their previous value."
        end

        clauses
      end

      def post_update(project_ids)
        return unless project_ids.present?

        Security::AnalyzersStatus::ScheduleSettingChangedUpdateWorker.perform_async(project_ids, "secret_detection")
      end
    end
  end
end
