# frozen_string_literal: true

module Gitlab
  module Ai
    module DapFactory
      class ProjectConfiguration
        class ProjectChecker
          include Gitlab::Utils::StrongMemoize

          def initialize(configuration, project)
            @configuration = configuration
            @project = project
            @errors = []
            @warnings = []
          end

          def check
            check_statuses
            check_flows
            warn_chaining_off

            Result.new(configuration: (configuration if errors.empty?), errors: errors.freeze,
              warnings: warnings.freeze)
          end

          private

          attr_reader :configuration, :project, :errors, :warnings

          def error(path, code, message)
            errors << Message.new(path: path, code: code, message: message)
          end

          def warning(path, code, message)
            warnings << Message.new(path: path, code: code, message: message)
          end

          def check_statuses
            statuses = configuration.stages.select(&:enabled?).map { |stage| ["status.#{stage.key}", stage.status] }
            statuses << ["status.#{PLAN_APPROVED}", configuration.plan_approved_status]

            statuses.each do |path, status|
              next if status.nil? || project_status_names.include?(status)

              error(path, :unknown_status, unknown_status_message(status))
            end
          end

          def unknown_status_message(status)
            match = project_status_names.find { |name| name.casecmp?(status) }
            unless match
              return format(s_('DapSoftwareFactory|"%{status}" is not a work item status in this project.'),
                status: status)
            end

            format(s_('DapSoftwareFactory|"%{status}" is not a work item status in this project. ' \
              'Did you mean "%{match}"?'), status: status, match: match)
          end

          def project_status_names
            project.root_ancestor.statuses.map(&:name)
          end
          strong_memoize_attr :project_status_names

          def check_flows
            stages = configuration.stages.select { |stage| stage.runs_flow? && stage.flow }
            custom, foundational = stages.partition { |stage| stage.flow.is_a?(Integer) }

            foundational.each { |stage| check_foundational_flow(stage) }
            check_custom_flows(custom)
          end

          def check_foundational_flow(stage)
            flow = ::Ai::Catalog::FoundationalFlow.find_by_reference(stage.flow) # rubocop:disable Gitlab/Ai/AvoidFoundationalFlowStringLookup -- the reference comes from the file
            unless flow
              return error("stages.#{stage.key}.flow", :unknown_foundational_flow,
                format(s_('DapSoftwareFactory|%{flow} is not a foundational flow. Use the reference of a ' \
                  'foundational flow, such as developer/v1.'), flow: stage.flow))
            end

            check_foundational_flow_available(stage, flow)
            warn_fix_loop_not_applied(stage, stage.flow) if review?(stage)
          end

          def check_foundational_flow_available(stage, flow)
            return if flow.available_for?(project.root_ancestor)

            error("stages.#{stage.key}.flow", :foundational_flow_unavailable,
              format(s_('DapSoftwareFactory|%{flow} is not available for this project, so %{stage} cannot run it. ' \
                'Use another flow.'), flow: stage.flow, stage: stage.key.capitalize))
          end

          def check_custom_flows(stages)
            return if stages.empty?

            items = enabled_flow_items(stages.map(&:flow).uniq)

            stages.each do |stage|
              item = items[stage.flow]
              problem = flow_problem(item)
              next error("stages.#{stage.key}.flow", problem.first, format(problem.last, flow: stage.flow)) if problem

              warn_fix_loop_not_applied(stage, item.foundational_flow_reference) if review?(stage)
            end
          end

          # @note Returns only items enabled in the project, so a missing, private or not enabled item gives one
          #   answer and the file cannot probe which items exist.
          def enabled_flow_items(ids)
            items = ::Ai::Catalog::Item.not_deleted.id_in(ids).index_by(&:id)
            enabled_ids = ::Ai::Catalog::ItemConsumer.for_projects(project).by_enabled(true).for_item(items.keys)
              .pluck_item_ids(items.size)

            items.slice(*enabled_ids)
          end

          def flow_problem(item)
            return [:flow_not_enabled, flow_not_enabled_message] unless item
            return if item.flow? || item.third_party_flow?

            [:not_a_flow, s_('DapSoftwareFactory|%{flow} is turned on in this project, but it is not a flow.')]
          end

          def flow_not_enabled_message
            if ::Feature.enabled?(:ai_catalog_group_inherited_consumers, project.root_ancestor)
              s_('DapSoftwareFactory|%{flow} is a flow that has not been turned on in this project. Flows that are ' \
                'on based on group inheritance cannot be used in a stage.')
            else
              s_('DapSoftwareFactory|%{flow} has not been turned on for this project. To use this flow, turn it on ' \
                'in the AI Catalog first.')
            end
          end

          def warn_fix_loop_not_applied(stage, reference)
            return if reference == ::Ai::FlowTriggers::FixLoop.developer_reference

            warning("stages.#{stage.key}.flow", :fix_loop_not_applied,
              format(s_('DapSoftwareFactory|%{flow} is not GitLab Duo Developer, so the fix loop does not apply. ' \
                'The flow runs on every request for changes, and `stages.review.max_fix_runs` does not limit it.'),
                flow: stage.flow))
          end

          def warn_chaining_off
            return if ::Feature.enabled?(:ai_flow_trigger_chaining, project.root_ancestor)

            configuration.stages.select { |stage| stage.runs_flow? && !stage.checkpoint? }.each do |stage|
              warning("stages.#{stage.key}", :chaining_off,
                s_('DapSoftwareFactory|Flow chaining is off for this group, so the work item does not move to the ' \
                  'next status when the flow finishes.'))
            end

            return unless configuration.stage('review').runs_flow?

            warning('stages.review', :chaining_off,
              s_('DapSoftwareFactory|Flow chaining is off for this group, so a request for changes by ' \
                'GitLab Duo Code Review starts no fix run.'))
          end

          def review?(stage)
            stage.key == 'review'
          end
        end
      end
    end
  end
end
