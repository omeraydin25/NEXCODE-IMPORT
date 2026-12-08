# frozen_string_literal: true

module Gitlab
  module Ai
    module DapFactory
      class ProjectConfiguration
        module V2
          class Serializer
            class << self
              def dump(configuration)
                stages = configuration.stages.to_h { |stage| [stage.key, dump_stage(stage, configuration.review)] }

                {
                  'schema' => Parser::SCHEMA,
                  'name' => configuration.name,
                  'description' => configuration.description,
                  'visibility' => configuration.visibility,
                  'status' => STATUS_KEYS.index_with { |key| configuration.status(key) }.compact.presence,
                  'stages' => stages,
                  'system' => { 'definition_version' => configuration.definition_version }.compact.presence,
                  'yaml_definition' => configuration.yaml
                }.compact
              end

              def load(definition)
                statuses = definition['status'] || {}
                review = definition.dig('stages', 'review') || {}

                ProjectConfiguration.new(
                  schema: definition['schema'],
                  name: definition['name'],
                  description: definition['description'],
                  visibility: definition['visibility'],
                  stages: STAGES.map { |key| load_stage(key, definition.dig('stages', key), statuses[key]) },
                  plan_approved_status: statuses[PLAN_APPROVED],
                  review: Review.new(reviewer: review['reviewer'], max_fix_runs: review['max_fix_runs']),
                  yaml: definition['yaml_definition'],
                  definition_version: definition.dig('system', 'definition_version')
                )
              end

              private

              def dump_stage(stage, review)
                definition = {
                  'enabled' => stage.enabled?,
                  'manual' => stage.manual?,
                  'checkpoint' => stage.checkpoint?,
                  'mark_merge_requests_ready' => stage.mark_merge_requests_ready,
                  'flow' => stage.flow,
                  'metadata' => stage.metadata
                }

                if stage.key == 'review'
                  definition.merge!('reviewer' => review.reviewer, 'max_fix_runs' => review.max_fix_runs)
                end

                definition.compact
              end

              def load_stage(key, value, status)
                return Stage.disabled(key, status: status) unless value

                Stage.new(key: key, enabled: value['enabled'], manual: value['manual'],
                  checkpoint: value['checkpoint'], flow: value['flow'],
                  mark_merge_requests_ready: value['mark_merge_requests_ready'], metadata: value['metadata'],
                  status: status)
              end
            end
          end
        end
      end
    end
  end
end
