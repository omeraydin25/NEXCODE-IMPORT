# frozen_string_literal: true

module Gitlab
  module Ai
    module DapFactory
      class ProjectConfiguration < Data.define(:schema, :name, :description, :visibility, :stages,
        :plan_approved_status, :review, :yaml, :definition_version)
        STAGES = Stages::KEYS
        PLAN_APPROVED = 'plan_approved'
        STATUS_KEYS = [*STAGES, PLAN_APPROVED].freeze

        ALWAYS_CHECKPOINT_STAGES = %w[review].freeze

        Stage = Data.define(:key, :enabled, :manual, :checkpoint, :flow, :mark_merge_requests_ready, :metadata,
          :status) do
          def self.disabled(key, status: nil)
            new(key: key, enabled: false, manual: false, checkpoint: ALWAYS_CHECKPOINT_STAGES.include?(key),
              flow: nil, mark_merge_requests_ready: false, metadata: nil, status: status)
          end

          def enabled?
            enabled
          end

          def manual?
            manual
          end

          def checkpoint?
            checkpoint
          end

          def runs_flow?
            enabled? && !manual?
          end
        end

        Review = Data.define(:reviewer, :max_fix_runs)

        def initialize( # rubocop:disable Metrics/ParameterLists -- keyword defaults for the Data members
          schema:, name:, stages:, plan_approved_status:, review:, description: nil, visibility: nil, yaml: nil,
          definition_version: nil)
          super
        end

        def stage(key)
          stages.find { |stage| stage.key == key.to_s }
        end

        def status(key)
          key.to_s == PLAN_APPROVED ? plan_approved_status : stage(key)&.status
        end

        def next_enabled_stage_after(key)
          index = STAGES.index(key.to_s)
          return unless index

          stages.drop(index + 1).find(&:enabled?)
        end
      end
    end
  end
end
