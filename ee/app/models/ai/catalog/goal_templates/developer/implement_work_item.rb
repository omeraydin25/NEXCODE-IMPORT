# frozen_string_literal: true

module Ai
  module Catalog
    module GoalTemplates
      class Developer
        # One goal for every event that asks the agent to implement a work item of any type.
        # An assignment and a status change differ only in who asked, not in the work.
        class ImplementWorkItem
          TEMPLATE = <<~GOAL.strip
            @%{triggered_by_username} asked you to solve the following %{resource_name}: %{resource_url}

            Fetch the details and understand the problem thoroughly before writing any code. If it is a bug, find the root cause. Otherwise, work out what the change requires. Either way, find where in the codebase the relevant logic lives. If there are multiple possible approaches, reason about the tradeoffs and pick the simplest one that fully addresses the %{resource_name}. Implement your solution, verify it works, then create a merge request with your changes.%{workplan_section}

            When you have completed your work, @mention @%{triggered_by_username} in a comment on the %{resource_name} to notify them. Assign @%{triggered_by_username} as the assignee of the merge request unless told differently.%{description_lines_section}
          GOAL

          # A Workplan holds up to 128 KiB, twice the goal limit. These caps keep the full goal
          # under Workflow::GOAL_MAX_LENGTH and GOAL_MAX_BYTESIZE. The full goal is the inlined
          # Workplan, the rest of this template, and a stored trigger goal. The Developer flow
          # accepts a trigger goal (accepts_trigger_goal), and RunService puts it before this goal.
          # The schema ai_flow_trigger_goals.json allows 4,096 characters of up to 4 bytes each.
          # The rest of this template holds the metadata lines (METADATA_MAX_LENGTH), a username
          # of up to 255 characters three times, and the URL of the work item twice: once in the
          # first line and once in the closing line. The caps leave room for a URL of about
          # 1,000 characters.
          WORKPLAN_INLINE_MAX_LENGTH = 55_000
          WORKPLAN_INLINE_MAX_BYTESIZE = 96.kilobytes
          WORKPLAN_TAG = %r{<\s*/?\s*workplan\s*>}i

          # The trigger events whose sessions get this goal for a work item (Developer.handler_for).
          CLOSING_TRIGGER_EVENTS = %w[work_item assign].freeze

          # The goal gives the agent a closing line, so that the description shows that the merge
          # request closes the work item. GitLab also adds the closing link itself (closing_work_item).
          #
          # The goal gives the agent quick actions that copy the labels and the milestone of the
          # work item to the merge request. /copy_metadata does this in one line, but AI workflows
          # cannot use it (EE::QuickActions::InterpretService::ALLOWED_AI_QUICK_ACTIONS), and the
          # API then refuses the merge request.
          #
          # A quick action renders its argument as Markdown, so a title such as "Sprint #12" breaks
          # a name reference. So the lines refer to a label by ID and to a project milestone by URL.
          # Each selects that label or milestone, or nothing when the merge request cannot use it.
          # A group milestone has no such reference, so it gets a name reference. When Markdown
          # splits the name, the quick action selects nothing. When Markdown decodes the name,
          # it can select another milestone of the group.
          #
          # A line goes in only when all the lines fit in METADATA_MAX_LENGTH, because a milestone
          # title has no length limit.
          METADATA_MAX_LENGTH = 2_000
          # The goal leaves out a group milestone when its title has one of these:
          # - A quote, which ends a name reference.
          # - A line break, which splits the quick action.
          # - A backslash or an HTML entity, which Markdown decodes to another name.
          # - The tag of the trigger goal, which the full goal removes, so the name changes.
          UNNAMEABLE_TITLE = Regexp.union(/\R|"|\\|&#?\w+;/, Base::TRIGGER_GOAL_TAG)

          # The REST API does not return the Workplan. Variables keep the query a constant,
          # so the spec can validate it against the schema.
          WORKPLAN_QUERY = <<~GRAPHQL.squish
            query($fullPath: ID!, $iid: String!) {
              project(fullPath: $fullPath) {
                workItems(iid: $iid) { nodes { features { agentPlan { content } } } }
              }
            }
          GRAPHQL

          def self.template
            TEMPLATE
          end

          def self.vars(resource:, params:, **_)
            resource_name = Developer.resource_display_name(resource)
            resource_url = Gitlab::UrlBuilder.build(resource)

            {
              resource_url: resource_url,
              resource_name: resource_name,
              triggered_by_username: params[:triggered_by_username].to_s,
              workplan_section: workplan_section(resource, resource_name),
              description_lines_section: description_lines_section(resource, resource_name, resource_url)
            }
          end

          # @param workflow [Ai::DuoWorkflows::Workflow] the session that creates the merge request
          # @return [WorkItem, nil] the work item of the session, or nil for another event
          # @note A mention can ask for only a part of the work, so it closes nothing.
          def self.closing_work_item(workflow)
            workflow.work_item if CLOSING_TRIGGER_EVENTS.include?(workflow.trigger_event_type)
          end

          # @param resource [Issue] the work item, or the issue of the work item
          # @param resource_name [String] the name of the resource in the goal
          # @param only_to_implement [Boolean] whether the agent follows the Workplan only when the
          #   request is to implement the work item, because the goal also answers other requests
          # @return [String] the section that gives the agent the Workplan, or '' without one
          def self.workplan_section(resource, resource_name, only_to_implement: false)
            content = strip_workplan_tags(workplan_content(resource))
            return '' if content.blank?

            follow = follow_workplan(resource_name, only_to_implement)

            if content.length <= WORKPLAN_INLINE_MAX_LENGTH && content.bytesize <= WORKPLAN_INLINE_MAX_BYTESIZE
              inline_workplan_section(content, resource_name, follow)
            elsif resource.project
              fetch_workplan_section(resource, resource_name, follow)
            else
              # The fetch query needs a project. Without one, the agent works from the details.
              ''
            end
          end

          def self.description_lines_section(resource, resource_name, resource_url)
            quick_actions = metadata_quick_actions(resource)
            lines = ["Closes #{resource_url}", *quick_actions.values]
            if quick_actions.any?
              metadata = ", and give it the #{quick_actions.keys.join(' and ')} of the #{resource_name}"
            end

            add = lines.one? ? 'Add this line' : 'Add these lines'
            each = 'each ' unless lines.one?

            <<~SECTION.chomp.prepend("\n\n")
              Make the merge request close the #{resource_name}#{metadata}. #{add} unchanged at the end of the merge request description, #{each}at the start of its own line and outside any code block:

              #{lines.join("\n")}
            SECTION
          end

          # The name of each kind of metadata, mapped to its quick action.
          def self.metadata_quick_actions(resource)
            lines = {
              'labels' => label_quick_action(resource),
              'milestone' => milestone_quick_action(resource.milestone)
            }

            lines.compact.each_with_object({}) do |(name, line), fitted|
              fitted[name] = line if [*fitted.values, line].join("\n").length <= METADATA_MAX_LENGTH
            end
          end

          # An archived label is never applied, so it is left out.
          def self.label_quick_action(resource)
            labels = resource.labels.reject(&:archived).sort_by(&:id)
            "/label #{labels.map { |label| label.to_reference(format: :id) }.join(' ')}" if labels.any?
          end

          def self.milestone_quick_action(milestone)
            return unless milestone
            return "/milestone #{Gitlab::UrlBuilder.build(milestone)}" if milestone.project_milestone?
            return if milestone.title.match?(UNNAMEABLE_TITLE)

            "/milestone #{milestone.to_reference(format: :name)}"
          end

          def self.inline_workplan_section(content, resource_name, follow)
            <<~SECTION.chomp.prepend("\n\n")
              The #{resource_name} has a Workplan, included below. #{follow}

              <workplan>
              #{content}
              </workplan>
            SECTION
          end

          def self.fetch_workplan_section(resource, resource_name, follow)
            <<~SECTION.chomp.prepend("\n\n")
              The #{resource_name} has a Workplan that is too large to include here. Read it before you write any code. The REST API does not return the Workplan, so fetch it with this command:

              ```sh
              glab api graphql -f query='#{WORKPLAN_QUERY}' -f fullPath='#{resource.project.full_path}' -f iid='#{resource.iid}'
              ```

              #{follow}
            SECTION
          end

          def self.follow_workplan(resource_name, only_to_implement)
            follow = only_to_implement ? "When the request is to implement the #{resource_name}, follow" : 'Follow'
            other_requests = ' For any other request, use the Workplan only as context.' if only_to_implement

            "#{follow} the Workplan as your implementation plan unless you find a good reason not to. " \
              "If you deviate from it, state each deviation and its reason in the merge request description. " \
              "The Workplan does not replace the #{resource_name} itself: still read its description and " \
              "comments for the product context you need to make good decisions while you implement. " \
              "If the description and the Workplan disagree, follow the Workplan, because it is the result " \
              "of planning.#{other_requests}"
          end

          # Reads through the widget, as GraphQL does, so the goal holds no Workplan that the UI
          # and the API hide: the widget applies the work item type, license and feature flag.
          def self.workplan_content(resource)
            work_item = resource.is_a?(::WorkItem) ? resource : ::WorkItem.find_by_id(resource.id)
            work_item&.get_widget(:agent_plan)&.content
          end

          # One pass, linear in the content. Each tag becomes a separator that WORKPLAN_TAG
          # cannot match, so the text around a tag cannot join into a new one:
          # <work<workplan>plan> becomes <work_plan>. A space would not work, because the
          # pattern allows whitespace inside a tag: <<workplan>workplan> would become
          # < workplan>.
          def self.strip_workplan_tags(text)
            text.to_s.gsub(WORKPLAN_TAG, '_')
          end

          private_class_method :description_lines_section, :metadata_quick_actions, :label_quick_action,
            :milestone_quick_action, :inline_workplan_section, :fetch_workplan_section,
            :follow_workplan, :workplan_content, :strip_workplan_tags
        end
      end
    end
  end
end
