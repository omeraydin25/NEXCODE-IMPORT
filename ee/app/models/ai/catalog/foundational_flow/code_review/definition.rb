# frozen_string_literal: true

module Ai
  module Catalog
    class FoundationalFlow
      module CodeReview
        module Definition
          module_function

          REFERENCE = 'code_review/v1'
          STANDARD_REFERENCE = 'standard_code_review/v1'
          CONTEXT_CATEGORY = 'code_review_context'
          CHECKOUT_SURFACE = 'checkout'
          SURFACES = %w[merge_request checkout].freeze
          STANDARD_UNAVAILABLE_MESSAGES = {
            feature_disabled: 'Standard reviews are not available because the ' \
              '`duo_code_review_standard_flow` feature flag is disabled',
            beta_flows_disabled: 'Standard reviews need GitLab Duo experiment and beta features, which are ' \
              "turned off for this project's top-level group or instance",
            depth_not_allowed: 'Standard reviews are turned off for this project. Turn on ' \
              '"Allow Standard reviews" in the merge request settings'
          }.freeze
          private_constant :REFERENCE, :STANDARD_REFERENCE, :CHECKOUT_SURFACE, :SURFACES,
            :STANDARD_UNAVAILABLE_MESSAGES

          # Accepts a bare IID or a same-project MR URL, tolerating suffixes from
          # browser-copied URLs (/diffs, ?query, #note anchors).
          MERGE_REQUEST_RESOLVER = ->(project:, goal:) do
            goal = goal.to_s.strip
            iid = if /\A\d+\z/.match?(goal)
                    goal
                  else
                    project_url = ::Gitlab::Routing.url_helpers.project_url(project)
                    goal[%r{\A#{Regexp.escape(project_url)}/-/merge_requests/(\d+)(?:[/?#]|\z)}, 1]
                  end

            project.merge_requests.find_by_iid(iid) if iid
          end

          # Shares the Standard check with flow_version_resolver, so the Standard flow runs on its own model setting.
          AI_FEATURE_RESOLVER = ->(current_user:, container:, additional_context:) do
            "review_merge_request_dap_standard" if standard_review?(container, additional_context)
          end
          private_constant :MERGE_REQUEST_RESOLVER, :AI_FEATURE_RESOLVER

          def configuration
            {
              foundational_flow_reference: REFERENCE,
              flow_version: '^4.0.0',
              display_name: s_(
                "FoundationalFlow|Code Review"
              ),
              description: s_(
                "FoundationalFlow|Streamline code reviews by analyzing code changes and relevant " \
                  "codebase context. " \
                  "[How can I use this flow](https://docs.gitlab.com/user/duo_agent_platform/flows/foundational_flows/code_review/#use-the-flow)?"
              ),
              avatar: "code-review-flow.png",
              feature_maturity: "ga",
              ai_feature: "review_merge_request_dap",
              ai_feature_resolver: AI_FEATURE_RESOLVER,
              agent_privileges: [
                ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB,
                ::Ai::DuoWorkflows::Workflow::AgentPrivileges::RUN_COMMANDS,
                ::Ai::DuoWorkflows::Workflow::AgentPrivileges::USE_GIT,
                ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_ONLY_FILES
              ],
              # Code Review posts its own progress note when a review starts, so it
              # opts out of the generic agent-session-started system note.
              suppress_agent_session_note: true,
              # Code Review sets the goal to the merge request iid, so the noteable
              # resolves to that merge request and the session links to it.
              noteable_resolver: MERGE_REQUEST_RESOLVER,
              # Flow versions below 3.0.0 resolve their target MR with find_by_iid(goal),
              # so anything else fails only after the LLM steps have run and been billed.
              # Reject invalid goals upfront and normalize URL goals to a bare IID.
              start_request_validator: ->(container:, goal:, additional_context:, client_executed:) do
                surface = review_surface(additional_context)

                unless surface.nil? || SURFACES.include?(surface)
                  next ServiceResponse.error(
                    message: "code_review_context.surface must be one of #{SURFACES.join(', ')}",
                    reason: :invalid_additional_context
                  )
                end

                # A checkout review reads the client's working tree, so a server-started
                # run has nothing to review and its goal is free text.
                if surface == CHECKOUT_SURFACE
                  unless client_executed
                    next ServiceResponse.error(
                      message: 'Checkout reviews run on the client and cannot be started on the server',
                      reason: :invalid_goal
                    )
                  end

                  next validate_checkout_availability(container) || validate_checkout_goal(goal)
                end

                unless container.is_a?(Project)
                  next ServiceResponse.error(
                    message: 'Code reviews require a project context',
                    reason: :invalid_goal
                  )
                end

                merge_request = MERGE_REQUEST_RESOLVER.call(project: container, goal: goal)

                unless merge_request
                  next ServiceResponse.error(
                    message: 'The goal for code reviews must be a merge request IID or a full merge request URL',
                    reason: :invalid_goal
                  )
                end

                ServiceResponse.success(payload: { goal: merge_request.iid.to_s })
              end,
              triggers: [],
              # Standard runs where the requested level or the project's default level asks for it.
              flow_version_resolver: ->(container:, user:, additional_context:) do
                [STANDARD_REFERENCE, '1.0.0'] if standard_review?(container, additional_context)
              end,
              additional_context_resolver: Context,
              context_category_alias: CONTEXT_CATEGORY
            }
          end

          # A level asked for in code_review_context wins over the project's default level,
          # but neither runs Standard where the project's settings don't allow it.
          def standard_review?(container, additional_context)
            return false unless container.is_a?(Project)
            return false unless ::Gitlab::Duo::CodeReview.standard_available?(project: container)

            # API clients can send code_review_context too, so its `depth` field keeps that name.
            level = review_context_field(additional_context, 'depth').presence_in(::Gitlab::Duo::CodeReview::LEVELS) ||
              ::Gitlab::Duo::CodeReview.default_level(container)

            level == ::Gitlab::Duo::CodeReview::STANDARD_LEVEL
          end

          def review_surface(additional_context)
            review_context_field(additional_context, 'surface')
          end

          # Content that is not a JSON object belongs to the flow, not Rails, and means no value.
          def review_context_field(additional_context, field)
            entry = Array(additional_context).find do |context|
              (context['Category'] || context[:Category]) == CONTEXT_CATEGORY
            end
            return unless entry

            content = ::Gitlab::Json::SafeParser.parse((entry['Content'] || entry[:Content]).to_s)
            content[field].presence&.to_s if content.is_a?(Hash)
          rescue JSON::ParserError
            nil
          end

          # @param container [Project, Namespace]
          # @return [ServiceResponse, nil] an error, or nil when a checkout review may run
          # @note The client picks the Standard flow for a checkout review, so
          #   flow_version_resolver never applies the Standard availability rules to it.
          def validate_checkout_availability(container)
            unless container.is_a?(Project)
              return ServiceResponse.error(
                message: 'Checkout reviews require a project context',
                reason: :invalid_goal
              )
            end

            reason = ::Gitlab::Duo::CodeReview.standard_unavailable_reason(project: container)
            return unless reason

            ServiceResponse.error(
              message: STANDARD_UNAVAILABLE_MESSAGES.fetch(reason),
              reason: :standard_review_unavailable
            )
          end

          def validate_checkout_goal(goal)
            goal = goal.to_s.strip

            if goal.empty?
              return ServiceResponse.error(
                message: 'The goal for a checkout review must describe what to review',
                reason: :invalid_goal
              )
            end

            ServiceResponse.success(payload: { goal: goal })
          end
        end
      end
    end
  end
end
