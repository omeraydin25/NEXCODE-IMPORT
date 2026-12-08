# frozen_string_literal: true

module Ai
  module Catalog
    module GoalTemplates
      class Developer
        # One goal for each fix run of the review loop. Rails fills the lines that change between runs from the facts
        # that the loop checked, so the goal never states a fact that the run does not have. The reviewer's name is
        # never an @-mention: a mention of GitLab Duo starts a Duo Code Review chat.
        class FixRun
          TEMPLATE = <<~GOAL.strip
            %{context}
            Bring the merge request to a state that is ready for the next review, the way a good engineer would.

            - Work only on this merge request and push to its source branch.%{threads_rule}
            - Fix pipeline failures that this merge request causes. Leave failures that it does not cause, and explain them in one note on the merge request.
            - If nothing needs a change, do not push.%{no_push_result}
            - Push all fixes in one push: each push starts a new review and a new pipeline. So do not wait for, retry, or cancel pipelines.
            - Do not change the title, labels, or draft state, and do not @-mention anyone%{reviewer_clause}. The review loop depends on these.
          GOAL

          def self.template
            TEMPLATE
          end

          # @param params [Hash] `action`, `reviewer_username`, and for `pipeline_failed` also `pipeline_url` and
          #   `reviewer_approved`
          def self.vars(resource:, params:, **_)
            url = Gitlab::UrlBuilder.build(resource)
            reviewer = params[:reviewer_username].to_s

            action = params[:action].to_s
            action_vars = case action
                          when 'requested_changes' then requested_changes_vars(url, reviewer)
                          when 'pipeline_failed'
                            pipeline_failed_vars(url, reviewer, params[:pipeline_url],
                              approved: reviewer.present? && params[:reviewer_approved] == true)
                          else raise Base::UnsupportedEventError, "Unsupported fix run action: #{action.inspect}"
                          end

            action_vars.merge(reviewer_clause: reviewer.present? ? ", including #{reviewer}" : '')
          end

          # The stop and the draft after a run without a push come from FixLoop::FixRunEndedCheck#pushed? and
          # FixLoop::StopService#fix_run_without_push_note.
          def self.requested_changes_vars(resource_url, reviewer)
            {
              context: "The reviewer #{reviewer} requested changes on the merge request #{resource_url}.",
              threads_rule: "\n- For each unresolved thread that #{reviewer} started, change the code or decide that " \
                "no change is needed, and reply in the thread with what you did and why. Do not resolve the threads.",
              no_push_result: ' Then no new review starts, so the review loop stops and marks the merge request ' \
                'as a draft.'
            }
          end

          # The approval and the ready note are facts only when the loop checked the approval. The check does not prove
          # the order of the approval and the failure, so the opening states none. Without the threads rule, a run after
          # an approval does not widen to non-blocking threads.
          def self.pipeline_failed_vars(resource_url, reviewer, pipeline_url, approved:)
            approval = ", and the reviewer #{reviewer} approved the merge request" if approved

            {
              context: "The pipeline #{pipeline_url} of the merge request #{resource_url} failed#{approval}.",
              threads_rule: '',
              no_push_result: approved ? ' Then the review loop tells the author that the merge request is ready.' : ''
            }
          end
          private_class_method :requested_changes_vars, :pipeline_failed_vars
        end
      end
    end
  end
end
