# frozen_string_literal: true

module Ci
  class PipelineScheduleVariable < Ci::ApplicationRecord
    include Ci::HasVariable
    include Ci::RawVariable
    include Ci::SizeLimitedVariable

    ignore_column :value, remove_with: '19.1', remove_after: '2026-05-21' # https://gitlab.com/gitlab-org/gitlab/-/work_items/592747

    belongs_to :pipeline_schedule

    delegate :project, to: :pipeline_schedule

    validates :key, presence: true, uniqueness: { scope: :pipeline_schedule_id }

    def self.limits_doc_link
      Rails.application.routes.url_helpers.help_page_url(
        'ci/pipelines/schedules.md', anchor: 'pipeline-schedule-variable-limits'
      )
    end

    private

    def size_limit_owner
      pipeline_schedule&.project
    end

    def size_limit_enforced?
      pipeline_schedule.variable_limits_enforced?
    end
  end
end
