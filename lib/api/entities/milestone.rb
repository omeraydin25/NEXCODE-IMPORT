# frozen_string_literal: true

module API
  module Entities
    class Milestone < Grape::Entity
      expose :id, documentation: { type: 'Integer', format: 'int64', desc: 'ID of the milestone.' }
      expose :iid, documentation: {
        type: 'Integer', format: 'int64', desc: 'Internal ID of the milestone in the project or group.'
      }
      expose :project_id, documentation: {
        type: 'Integer', format: 'int64',
        desc: 'ID of the project the milestone belongs to. Returned only for project milestones.'
      }, if: ->(entity, options) {
        entity&.project_id
      }
      expose :group_id, documentation: {
        type: 'Integer', format: 'int64',
        desc: 'ID of the group the milestone belongs to. Returned only for group milestones.'
      }, if: ->(entity, options) { entity.group_id }
      expose :title, documentation: { type: 'String', desc: 'Name of the milestone.' }
      expose :description, documentation: {
        type: 'String', desc: 'Description of the milestone. `null` if it has none.'
      }
      expose :state, documentation: { type: 'String', desc: 'State of the milestone, `active` or `closed`.' }
      expose :created_at, documentation: {
        type: 'DateTime', desc: 'Date and time when the milestone was created.'
      }
      expose :updated_at, documentation: {
        type: 'DateTime', desc: 'Date and time when the milestone was last updated.'
      }
      expose :due_date, documentation: { type: 'Date', desc: 'Due date of the milestone. `null` if it has none.' }
      expose :start_date, documentation: { type: 'Date', desc: 'Start date of the milestone. `null` if it has none.' }
      expose :expired, documentation: { type: 'Boolean', desc: 'If `true`, the milestone has expired.' }

      expose :web_url, documentation: { type: 'String', desc: 'Web URL of the milestone.' } do |milestone, _options|
        Gitlab::UrlBuilder.build(milestone)
      end
    end
  end
end
