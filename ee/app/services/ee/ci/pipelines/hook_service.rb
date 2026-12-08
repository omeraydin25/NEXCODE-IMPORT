# frozen_string_literal: true

module EE
  module Ci
    module Pipelines
      module HookService
        def execute
          queue_pipeline_fix_run
          super
          execute_flow_triggers
        end

        private

        # A failed head pipeline of an approved merge request can start a fix run. It runs first, so an error of the
        # webhooks or the flow triggers does not skip it. Its own error must not stop the webhooks and the flow
        # triggers that follow.
        def queue_pipeline_fix_run
          ::Ai::FlowTriggers::FixLoop::PipelineFailedWorker.queue_for(pipeline)
        rescue StandardError => error
          ::Gitlab::ErrorTracking.track_exception(error, pipeline_id: pipeline.id)
        end

        def execute_flow_triggers
          # Do not trigger flows for pipelines that are controlled by GitLab.
          # Pipeline sources excluded from AI Flows (e.g., auto-fix):
          # - webide: Deprecated but may have lingering pipelines
          # - ondemand_dast_scan/ondemand_dast_validation: Ad-hoc user-triggered scans
          #   from Security UI; failures handled by vulnerability features
          # - security_orchestration_policy: Forced scans on projects without .gitlab-ci.yml;
          #   keep non-invasive since projects aren't pipeline-equipped
          # - pipeline_execution_policy_schedule: Group-level scheduled policies; auto-fix
          #   could introduce confusion for downstream projects (especially in large groups)
          # - container_registry_push: Event-based scans on image push; auto-fix lacks
          #   context of original uploader (exploring push-blocking instead)
          # - duo_workflow: Blocked to prevent recursive triggers
          # - external: Status placeholders from other CI systems; there is no
          #   GitLab CI configuration for a flow to act on
          return if flow_trigger_excluded_sources.key?(pipeline.source.to_sym)

          ::Ai::FlowTriggers::EventTriggerService.new(
            project: project,
            current_user: pipeline.user,
            event: ::Ci::Pipelines::HookService::HOOK_NAME,
            # Most projects have no flow triggers, so only build the payload once one needs it
            data: ::Gitlab::Lazy.new { hook_data }
          ).execute
        end

        def flow_trigger_excluded_sources
          ::Enums::Ci::Pipeline.gitlab_controlled_sources.merge(::Enums::Ci::Pipeline.sources.slice(:external))
        end
      end
    end
  end
end
