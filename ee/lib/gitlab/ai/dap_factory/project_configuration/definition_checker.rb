# frozen_string_literal: true

module Gitlab
  module Ai
    module DapFactory
      class ProjectConfiguration
        class DefinitionChecker
          def self.definition_for(version)
            current = Definition.current
            return current unless version && version >= current.minimum_version

            Definition.all.find { |definition| definition.version == version } || current
          end

          def initialize(configuration, definition = Definition.current)
            @configuration = configuration
            @definition = definition
            @errors = []
          end

          def check
            check_stages
            check_manual_stages
            check_next_stages
            check_targets
            check_shared_statuses
            check_plan_approved_status

            checked = configuration.with(definition_version: definition.version) if errors.empty? # rubocop:disable CodeReuse/ActiveRecord -- Data#with, not ActiveRecord
            Result.new(configuration: checked, errors: errors.freeze, warnings: [].freeze)
          end

          private

          attr_reader :configuration, :definition, :errors

          def error(path, code, message)
            errors << Message.new(path: path, code: code, message: message)
          end

          def stage_name(stage)
            stage.key.capitalize
          end

          def check_stages
            configuration.stages.select(&:enabled?).each do |stage|
              check_status(stage)
              next if stage.manual? || !definition.flow_stage?(stage.key)

              check_ready(stage)
              check_checkpoint(stage)
            end
          end

          def check_status(stage)
            return if stage.status

            error("status.#{stage.key}", :missing_status, format(s_('DapSoftwareFactory|%{stage} is enabled, so it ' \
              'must have a status. Add `%{status}`.'), stage: stage_name(stage), status: "status.#{stage.key}"))
          end

          def check_ready(stage)
            return unless stage.mark_merge_requests_ready
            return unless stage.checkpoint? || ALWAYS_CHECKPOINT_STAGES.include?(stage.key)

            error("stages.#{stage.key}.mark_merge_requests_ready", :ready_with_checkpoint, ready_message(stage))
          end

          def ready_message(stage)
            unless ALWAYS_CHECKPOINT_STAGES.include?(stage.key)
              return s_('DapSoftwareFactory|A stage with a checkpoint cannot mark merge requests ready, because a ' \
                'person moves the work on. Remove `mark_merge_requests_ready` or the checkpoint.')
            end

            format(s_('DapSoftwareFactory|%{stage} always has a checkpoint, so it cannot mark merge requests ready. ' \
              'Remove `mark_merge_requests_ready`.'), stage: stage_name(stage))
          end

          def check_checkpoint(stage)
            return unless ALWAYS_CHECKPOINT_STAGES.include?(stage.key) && !stage.checkpoint?

            path = "stages.#{stage.key}.checkpoint"
            error(path, :checkpoint_required,
              format(s_('DapSoftwareFactory|%{stage} always has a checkpoint. Remove `%{setting}`.'),
                stage: stage_name(stage), setting: path))
          end

          def check_manual_stages
            configuration.stages.select(&:enabled?).each do |stage|
              next if stage.manual? || definition.flow_stage?(stage.key)

              path = "stages.#{stage.key}"
              error("#{path}.manual", :manual_required, format(s_('DapSoftwareFactory|%{stage} has no flow in the ' \
                'Software Factory, so it must be manual. Set `%{setting}`, and remove any `flow`, `checkpoint`, ' \
                '`mark_merge_requests_ready` or `metadata` under it.'),
                stage: stage_name(stage), setting: "#{path}.manual: true"))
            end
          end

          def check_next_stages
            configuration.stages.select { |stage| stage.runs_flow? && !stage.checkpoint? }.each do |stage|
              next unless definition.flow_stage?(stage.key)
              next if ALWAYS_CHECKPOINT_STAGES.include?(stage.key)
              next if configuration.next_enabled_stage_after(stage.key)

              error("stages.#{stage.key}", :no_next_stage,
                format(s_('DapSoftwareFactory|%{stage} moves work on by itself, but no stage after it is enabled. ' \
                  'Enable a later stage, or set `%{setting}`.'),
                  stage: stage_name(stage), setting: "stages.#{stage.key}.checkpoint: true"))
            end
          end

          def check_targets
            definition.targets.each do |trigger, target_key|
              source = configuration.stage(trigger.needed_stage)
              target = configuration.stage(target_key)
              next unless source.runs_flow?
              next if target.runs_flow?

              error("stages.#{target.key}", :target_stage_not_running,
                format(s_('DapSoftwareFactory|%{source} sends work back to %{target}, so %{target} must be enabled ' \
                  'and not manual.'), source: stage_name(source), target: stage_name(target)))
            end
          end

          def check_shared_statuses
            with_status = configuration.stages.select { |stage| stage.enabled? && stage.status }

            with_status.group_by { |stage| stage.status.downcase }.each_value do |sharing|
              flow_stage = sharing.find { |stage| stage.runs_flow? && definition.flow_stage?(stage.key) }
              next if sharing.one? || flow_stage.nil?

              names = sharing.map { |stage| stage_name(stage) }.to_sentence
              sharing.each do |stage|
                error("status.#{stage.key}", :duplicate_status,
                  format(s_('DapSoftwareFactory|%{stages} cannot share the status "%{status}", because %{stage} ' \
                    'runs a flow. A stage that runs a flow must have its own status.'),
                    stages: names, status: stage.status, stage: stage_name(flow_stage)))
              end
            end
          end

          def check_plan_approved_status
            approved = configuration.plan_approved_status
            return unless approved

            configuration.stages.select(&:enabled?).each do |stage|
              next unless stage.status&.casecmp?(approved)

              error('status.plan_approved', :plan_approved_is_stage_status,
                format(s_('DapSoftwareFactory|`status.plan_approved` cannot be "%{status}", because it is the status ' \
                  'of %{stage}. Use a status that no stage uses.'), status: approved, stage: stage_name(stage)))
            end
          end
        end
      end
    end
  end
end
