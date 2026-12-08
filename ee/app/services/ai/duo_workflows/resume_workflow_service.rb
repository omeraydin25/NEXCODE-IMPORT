# frozen_string_literal: true

module Ai
  module DuoWorkflows
    class ResumeWorkflowService < StartWorkflowService
      include Gitlab::Utils::StrongMemoize

      # The GIT_CONFIG_* entry count varies, so a plain merge would leave the previous
      # job's higher indices behind when the count shrinks.
      CONDITIONAL_GIT_ENV_KEYS = /\AGIT_CONFIG_(?:KEY|VALUE)_\d+\z/

      private

      def variables
        # Preserve job variables from initial workload; refresh token variables, and the
        # flow identity with them, since the token is bound to it.
        # Git config is recomputed rather than preserved: a resumed workflow is a new
        # pipeline with a fresh clone, and the commands that depend on it are recomputed
        # too, so carrying the previous job's GIT_CONFIG_* forward would let a
        # dap_session_tracking_enabled? flip mid-workflow, or a workflow started before
        # an upgrade, leave the variables and the commands on opposite paths. The git
        # strategy variables are recomputed for the same reason, to match clone_commands.
        # A reference-repository job carried no runner-clone variables, so all of
        # git_clone_variables is recomputed for it in case the reference path is now off.
        previous_vars = previous_workload_variables
        return super if previous_vars.empty?

        skipped_checkout = previous_vars[:GIT_STRATEGY] == 'none'
        retry_variables = skipped_checkout ? {} : git_source_retry_variables
        git_strategy_variables =
          if skipped_checkout
            {}
          elsif previous_vars[:GIT_STRATEGY] == 'empty'
            git_clone_variables
          else
            git_strategy.variables
          end

        merged = previous_vars
          .except(
            :GET_SOURCES_ATTEMPTS, :DUO_SUSPEND_ON_INPUT_EXIT_CODE, :DUO_WORKFLOW_CAPSULE_SESSION,
            *previous_git_strategy_keys(previous_vars)
          )
          .reject { |key, _| key.to_s.match?(CONDITIONAL_GIT_ENV_KEYS) }
          .merge(retry_variables)
          .merge(git_strategy_variables)
          .merge(git_environment_variables)
          # This run's branch and ref, which the job checks out and the agent's context names.
          .merge(DUO_WORKFLOW_SOURCE_BRANCH: @source_branch)
          .merge(run_additional_context(previous_vars[:DUO_WORKFLOW_ADDITIONAL_CONTEXT_CONTENT]))
          .merge(token_variables)
          .merge(flow_identity_variables)
          # Recomputed so the exit code always matches this job's allow_failure.
          .merge(dynamic_suspension_variables)
          # Recomputed so the flag, or the session's coding environment, decides each job.
          .merge(capsule_session_variables)
          # The resumed job rebuilds the sandbox wrapper, which references these by name.
          .merge(sandbox.environment_variables)

        # The preserved `DUO_WORKFLOW_GOAL` is stale from the first run, so a
        # resume carrying a fresh goal has to override it.
        merged[:DUO_WORKFLOW_GOAL] = workflow_goal if @params[:goal].present?
        refresh_flow_config_variables(merged)
      end

      # @note The rest of the context belongs to the session, so only the standard context is rebuilt:
      #   its branch and workload ref describe the run, and the previous run's ref is gone.
      # @param previous [String, nil] the previous job's serialized context
      # @return [Hash] the variable to merge, or an empty hash to keep the previous one
      def run_additional_context(previous)
        envelopes = ::Gitlab::Json::SafeParser.parse(previous) if previous.present?
        return {} unless envelopes.is_a?(Array)

        return {} unless envelopes.any? { |envelope| standard_context_envelope?(envelope) }

        fresh = ::Ai::DuoWorkflows::BuildAdditionalContextService.standard_context_envelope(
          ::Ai::DuoWorkflows::AdditionalContext::StandardContextBuilder.build(**standard_context_params)
        )
        envelopes = envelopes.map { |envelope| standard_context_envelope?(envelope) ? fresh : envelope }

        { DUO_WORKFLOW_ADDITIONAL_CONTEXT_CONTENT: ::Gitlab::Json.dump(envelopes) }
      rescue JSON::ParserError
        {}
      end

      def standard_context_envelope?(envelope)
        envelope.is_a?(Hash) &&
          envelope['Category'] == ::Ai::DuoWorkflows::BuildAdditionalContextService::DWS_STANDARD_CONTEXT_CATEGORY
      end

      # The flag can change between runs, so the resumed job sends the flow the way this run
      # decided. A job that carried the flow inline and still does keeps its variable.
      def refresh_flow_config_variables(vars)
        return vars unless @params[:fetch_flow_config] || vars.key?(:DUO_WORKFLOW_FETCH_FLOW_CONFIG)

        vars.except(:DUO_WORKFLOW_FLOW_CONFIG, :DUO_WORKFLOW_FETCH_FLOW_CONFIG).merge(flow_config_variables)
      end

      def executor_cli_command
        cmd = super
        # `human_approval` nil (vs true/false) means no approve/reject decision;
        # omit the flag instead so ai-gateway treats `goal` as the reply.
        cmd += %( --approval #{@params[:human_approval]}) unless @params[:human_approval].nil?
        if @params[:human_message].present?
          cmd += %( --rejection-reason #{Shellwords.shellescape(@params[:human_message])})
        end

        cmd
      end

      # Only a reference-repository job sets `empty`. GIT_LFS_SKIP_SMUDGE is kept because
      # the runner-clone path sets it too, so it stays correct whichever path resume takes.
      def previous_git_strategy_keys(previous_vars)
        return [] unless previous_vars[:GIT_STRATEGY] == 'empty'

        [:GIT_STRATEGY, ::Gitlab::DuoWorkflow::GitStrategy::REFERENCE_REPOSITORY_PATH_VARIABLE.to_sym]
      end

      def previous_workload_variables
        return {} unless previous_workflow_build

        previous_workflow_build.yaml_variables.to_h { |v| [v[:key].to_sym, v[:value]] }
      end

      def previous_workflow_build
        @workflow.last_workload&.last_build
      end

      # @note Every CI resume passes here, including the ones that skip Runtimes::Ci, so a continuation's branch is
      #   decided here: the caller's, else the last run's, else the merge request's.
      # @return [String, nil] nil lets WorkloadBranchService fall back to the default branch
      def requested_source_branch
        super.presence || @workflow.last_run_source_branch || @workflow.merge_request&.source_branch
      end

      def ci_runtime_environment_key
        previous_workflow_build&.job_runtime_environment&.runtime_environment&.environment_key
      end

      # A resumed goal can be a user's free-text reply (see
      # ResumeWorkplanService), not the templated goal a fresh start carries.
      # The job trace is otherwise unmasked and often public, so this is not
      # echoed - same reasoning as DUO_WORKFLOW_ADDITIONAL_CONTEXT_CONTENT in
      # the parent class.
      def goal_echo_command
        nil
      end
    end
  end
end
