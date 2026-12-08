# frozen_string_literal: true

module Ai
  module DuoWorkflows
    # Executes the next run of a Duo session: the caller hands over a session
    # and what just happened (input arrived, a tool or plan approval was
    # decided), and the run goes to the runtime the flow's coding environment
    # implies unless the caller overrides it. Intended as the single entry
    # point every surface calls. Callers authorize the acting user; this
    # service refuses a run whose identity can't act (run_refusal).
    class ExecuteRunService
      include ::Gitlab::Loggable

      RUNTIMES = %i[ci workhorse].freeze
      SERVICE_ACCOUNT_BLOCKED_ERROR = "The flow's service account is blocked"
      SERVICE_ACCOUNT_NOT_MEMBER_ERROR = "The flow's service account isn't a member of this project"
      TURN_IN_PROGRESS_ERROR = 'The session is busy with a turn.'
      SESSION_ENDED_ERROR = 'This session ended.'
      SessionEndedError = Class.new(StandardError)
      SUPPORTED_CODING_ENVIRONMENTS = {
        ci: %i[full none],
        workhorse: %i[none]
      }.freeze
      # What the flow is told about this turn's surface. Every runtime forwards
      # these to BuildAdditionalContextService.
      CONTEXT_KEYS = %i[additional_context triggering_conversation event_type client_context].freeze

      def self.runtime_for(workflow_definition, override: nil, user: nil)
        runtime = override&.to_sym
        return runtime if RUNTIMES.include?(runtime)
        return if runtime

        ::Ai::Catalog::CodingEnvironment.default_runtime_for(workflow_definition, user: user)
      end

      # The runtime a session's next run uses: the caller's override, else the flow's default for a
      # first run, else the runtime the session last ran on.
      #
      # @param workflow [Ai::DuoWorkflows::Workflow]
      # @param override [Symbol, String, nil] :ci or :workhorse
      # @return [Symbol, nil] nil when the override is unknown or nothing resolves
      def self.runtime_for_session(workflow, override: nil)
        if override || workflow.created?
          return runtime_for(workflow.workflow_definition, override: override, user: workflow.user)
        end

        workflow.last_runtime
      end

      # Dispatch and the Workhorse :execute endpoint both call this and service_account_refusal, so they
      # refuse the same runs.
      #
      # @param identity [RunIdentity]
      # @return [ServiceResponse, nil]
      def self.run_refusal(identity)
        identity.refusal || flow_execution_refusal(identity)
      end

      # Read-only, so :execute can call it too. Any role counts: the role is the maintainer's choice. Not an
      # ability check, because before its link a composite account has no Duo entitlement of its own.
      #
      # @param identity [RunIdentity] one that acts as a service account
      # @return [ServiceResponse, nil]
      def self.service_account_refusal(identity)
        service_account = identity.service_account
        return service_account_error(SERVICE_ACCOUNT_BLOCKED_ERROR) unless service_account.active?
        return if identity.workflow.project.member?(service_account)

        service_account_error(SERVICE_ACCOUNT_NOT_MEMBER_ERROR)
      end

      def self.service_account_error(message)
        ServiceResponse.error(message: message, reason: :service_account_error)
      end

      # Whether the runtime can run the flow's coding environment. For callers that must refuse a
      # run before creating its session.
      #
      # @param runtime [Symbol, String] :ci or :workhorse
      # @param workflow_definition [String]
      # @param user [User, nil] the session's user
      # @return [Boolean]
      def self.supports?(runtime, workflow_definition, user: nil)
        coding_environment = ::Ai::Catalog::CodingEnvironment.resolve(
          workflow_definition: workflow_definition, user: user
        )

        SUPPORTED_CODING_ENVIRONMENTS.fetch(runtime.to_sym, []).include?(coding_environment)
      end

      # source_branch applies to CI runs only (see Runtimes::Ci). provision_membership is per caller until
      # the session decides it: https://gitlab.com/gitlab-org/gitlab/-/work_items/629005
      def initialize(
        workflow, event:, runtime: nil, context: {}, source_branch: nil, provision_membership: false,
        forward_client_ip: true
      )
        context = context.to_h
        unknown_keys = context.keys.map(&:to_sym) - CONTEXT_KEYS
        raise ArgumentError, "Unknown run context keys: #{unknown_keys.join(', ')}" if unknown_keys.any?

        @workflow = workflow
        @event = RunEvent.new(event)
        @runtime = runtime&.to_sym
        @context = context.symbolize_keys.compact
        @source_branch = source_branch
        @provision_membership = provision_membership
        @forward_client_ip = forward_client_ip
      end

      def execute
        @continuation = !workflow.created?

        return invalid_event unless event.valid_for?(workflow)
        return approval_with_message if event.approval_with_message?

        resolved_runtime = resolve_runtime
        return runtime_unknown unless resolved_runtime
        return runtime_mismatch(resolved_runtime) if runtime_mismatch?
        return unsupported_environment(resolved_runtime) unless supported?(resolved_runtime)
        return start_next_turn if next_turn?(resolved_runtime)

        start_run(resolved_runtime)
      end

      # "Allow flow execution" governs runs that act as the flow's service account, not runs as the user:
      # https://gitlab.com/gitlab-org/gitlab/-/work_items/629005#note_4191780129
      def self.flow_execution_refusal(identity)
        return unless identity.service_account?
        return if Ability.allowed?(identity.workflow.user, :execute_duo_workflow_in_ci, identity.workflow)

        ServiceResponse.error(
          message: identity.runtime == :ci ? 'Can not execute workflow in CI' : 'Can not execute workflow',
          reason: :feature_unavailable
        )
      end
      private_class_method :flow_execution_refusal

      private

      attr_reader :workflow, :event, :runtime, :context, :source_branch, :provision_membership, :forward_client_ip

      def start_run(resolved_runtime)
        refusal = prepare_run(RunIdentity.new(workflow, runtime: resolved_runtime))
        return refusal if refusal

        result = resolved_runtime == :ci ? start_ci_run : start_workhorse_run
        return result if result.error?

        ServiceResponse.success(message: result.message, payload: { workflow: workflow, **result.payload })
      end

      # @note Only CI sessions rest at idle. The Workhorse resume route takes the same claim itself.
      # @param resolved_runtime [Symbol]
      # @return [Boolean]
      def next_turn?(resolved_runtime)
        resolved_runtime == :ci && continuation? && workflow.idle?
      end

      # @note The claim only spans the check and the start: from then on the new CI job is the last workload,
      #   and its unfinished pipeline keeps the session busy.
      # @return [ServiceResponse]
      def start_next_turn
        claim = TurnClaim.new(workflow.id)
        return turn_in_progress(:claim_taken) unless claim.obtain

        begin
          blocker = next_turn_blocker
          return turn_in_progress(blocker) if blocker

          start_run(:ci)
        ensure
          claim.release
        end
      end

      # @note Read on the primary, so a turn another request just started counts. The next CI job waits for the
      #   previous one, which writes the cache and the environment the next turn resumes.
      # @return [Symbol, nil] which check holds the next turn back, or nil when it can start
      def next_turn_blocker
        ::Gitlab::Database::LoadBalancing::SessionMap
          .with_sessions(::Gitlab::Database::LoadBalancing.base_models)
          .use_primary do
            if Workflow.id_in(workflow.id).pick(:status) != workflow.status
              :status_changed
            elsif ::Ci::Pipeline.completed_statuses.exclude?(workflow.last_workload_pipeline_status)
              :previous_job_running
            end
          end
      end

      # Before dispatch on both runtimes, so a refused run never resets the messaging turn.
      def prepare_run(identity)
        refusal = self.class.run_refusal(identity)
        refusal ||= ci_runtime.flow_binding_refusal if identity.runtime == :ci
        return refusal if refusal
        return unless identity.service_account?

        ensure_service_account_member(identity)
      end

      # Checked before provisioning: adding Developer fails for an account with a higher role through the group.
      def ensure_service_account_member(identity)
        refusal = self.class.service_account_refusal(identity)
        return if refusal.nil?
        return refusal unless provision_membership && identity.service_account.active?

        provision_service_account(identity.service_account) || self.class.service_account_refusal(identity)
      end

      def provision_service_account(service_account)
        result = ::Ai::ServiceAccountMemberAddService.new(workflow.project, service_account).execute
        return self.class.service_account_error(result.message) if result.error?

        # A membership check earlier in this request may have cached the miss.
        workflow.project.team.purge_member_access_cache_for_user_id(service_account.id)
        nil
      end

      def ci_runtime
        @ci_runtime ||= ::Ai::DuoWorkflows::Runtimes::Ci.new(
          workflow, params_overrides: resume_params, context: context, source_branch: source_branch
        )
      end

      def start_ci_run
        message = write_mailbox_message
        result = ci_runtime.execute
        # This error comes after the pipeline exists, so its job still runs and reads the message.
        remove_mailbox_message(message) if result.error? && result.reason != :workflow_workload_failure

        result
      rescue SessionEndedError
        log_reply_refused('Duo session ended before the reply was stored')
        session_ended
      rescue ::Ai::DuoWorkflows::Event::MailboxLockTimeoutError
        # A stop or a checkpoint save holds the session row. Nothing was written, so the client can send it again.
        turn_in_progress(:session_row_locked)
      rescue StandardError
        remove_mailbox_message(message)
        raise
      end

      # @note A failed start removes it, so a run that never starts keeps today's delivery path.
      # @return [Ai::DuoWorkflows::Event, nil] the queued message, or nil when none is written
      def write_mailbox_message
        return unless event.input?
        return write_reply_message if continuation?

        # Only a session whose stop is final, because a stop hands its messages back for good.
        return unless workflow.from_pipeline?
        return unless ::Feature.enabled?(:duo_workflow_mailbox_messages, workflow.project)
        return if workflow.goal.blank?
        return unless mailbox_flow_version?

        ::Ai::DuoWorkflows::Event.queue_turn_start_message!(workflow: workflow)
      end

      # @note A session that took a message from the mailbox reads every later one from it too, whatever the flag
      #   says now: the gateway refuses a turn with no queued message. So the check reads the primary: a replica
      #   that lags behind the session's first message would send the reply as a goal the gateway refuses.
      # @raise [SessionEndedError] when a stop came in since the session was checked
      # @return [Ai::DuoWorkflows::Event, nil] the queued reply, or nil for a session without the mailbox
      def write_reply_message
        return unless mailbox_session?

        ::Ai::DuoWorkflows::Event.queue_reply_message!(workflow: workflow, text: event.text) || raise(SessionEndedError)
      end

      def mailbox_session?
        ::Gitlab::Database::LoadBalancing::SessionMap
          .with_sessions(::Gitlab::Database::LoadBalancing.base_models)
          .use_primary { ::Ai::DuoWorkflows::Event.mailbox_messages?(workflow: workflow) }
      end

      # @param message [String] what happened to the reply
      def log_reply_refused(message)
        ::Gitlab::AppLogger.info(
          build_structured_payload_labkit(message: message, ::Labkit::Fields::DUO_WORKFLOW_ID => workflow.id)
        )
      end

      # @note Uses the pinned flow version, or resolves one for a session that has none.
      def mailbox_flow_version?
        constraint = workflow.foundational_flow&.mailbox_flow_version
        return false unless constraint

        flow_version = workflow.foundational_flow_params[:flow_version]
        ::Ai::DuoWorkflows::FlowVersionConstraint.satisfied_by?(flow_version, constraint)
      end

      # @note Never raises, so the start's own error or response comes through.
      # @param message [Ai::DuoWorkflows::Event, nil] the message written for this start
      def remove_mailbox_message(message)
        return unless message

        ::Ai::DuoWorkflows::Event.remove_queued_mailbox_message(workflow: workflow, message: message)
      rescue StandardError => e
        ::Gitlab::ErrorTracking.track_exception(e, workflow_id: workflow.id)
      end

      def start_workhorse_run
        approval = event.approval? ? event.workhorse_approval : nil
        # A reply carries the user's text; the first turn passes none, so the
        # worker answers the session's own goal.
        goal = event.input? && workflow.input_required? ? event.text : nil
        # Before enqueueing, so the new job doesn't read the previous run's markers as its own.
        workflow.reset_messaging_run! if continuation?

        worker = ::Ai::Messaging::ServerSideTurnWorker
        # The worker's perform_async carries the request's IP. A request a provider such as Slack sends on
        # the user's behalf carries the provider's, which must not be checked as the user's.
        worker = worker.set(ip_address_state: nil) unless forward_client_ip
        worker.perform_async(workflow.id, approval, goal, context.as_json)

        ServiceResponse.success
      end

      def resolve_runtime
        self.class.runtime_for_session(workflow, override: runtime)
      end

      def runtime_mismatch?
        continuation? && runtime && runtime != workflow.last_runtime
      end

      def coding_environment
        @coding_environment ||= ::Ai::Catalog::CodingEnvironment.resolve(
          workflow_definition: workflow.workflow_definition, user: workflow.user
        )
      end

      def supported?(resolved_runtime)
        # Its privileges leave out the tools that need a checkout, as in web chat.
        return true if resolved_runtime == :workhorse && workflow.mcp_workhorse_session?

        self.class.supports?(resolved_runtime, workflow.workflow_definition, user: workflow.user)
      end

      # An approval answers through human_approval/human_message; an input reply
      # carries its text as the fresh goal, overriding the stale
      # DUO_WORKFLOW_GOAL in ResumeWorkflowService. Approval ignores text.
      def resume_params
        return {} unless continuation?
        return { human_approval: event.approved?, human_message: event.message } if event.approval?

        { goal: event.text }
      end

      def continuation?
        @continuation
      end

      # @param blocker [Symbol] which check held the next turn back
      # @return [ServiceResponse]
      def turn_in_progress(blocker)
        ::Gitlab::AppLogger.info(
          build_structured_payload_labkit(
            message: 'Duo session busy: next turn not started',
            ::Labkit::Fields::DUO_WORKFLOW_ID => workflow.id,
            blocker: blocker
          )
        )

        ServiceResponse.error(message: TURN_IN_PROGRESS_ERROR, reason: :turn_in_progress)
      end

      def session_ended
        ServiceResponse.error(message: SESSION_ENDED_ERROR, reason: :session_ended)
      end

      def invalid_event
        ServiceResponse.error(message: 'The event is invalid for this workflow', reason: :invalid_event)
      end

      def approval_with_message
        ServiceResponse.error(message: RunEvent::APPROVAL_WITH_MESSAGE_ERROR, reason: :approval_with_message)
      end

      def runtime_unknown
        ServiceResponse.error(message: 'Could not resolve a runtime for this workflow', reason: :runtime_unknown)
      end

      def runtime_mismatch(resolved_runtime)
        ServiceResponse.error(
          message: "The #{resolved_runtime} runtime does not match the workflow's #{workflow.last_runtime} runtime",
          reason: :runtime_mismatch
        )
      end

      def unsupported_environment(resolved_runtime)
        ServiceResponse.error(
          message: "The #{workflow.workflow_definition} flow requires #{coding_environment} coding environment, " \
            "which #{resolved_runtime} does not support",
          reason: :unsupported_environment
        )
      end
    end
  end
end
