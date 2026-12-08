# frozen_string_literal: true

module API
  module Entities
    class Iteration < Grape::Entity
      expose :id, documentation: { type: 'Integer', format: 'int64', example: 1, desc: 'ID of the iteration.' }
      expose :iid,
        documentation: { type: 'Integer', example: 1, desc: 'Internal ID of the iteration, unique within its group.' }
      expose :sequence,
        documentation: {
          type: 'Integer', example: 1,
          desc: 'Position of the iteration in its iteration cadence, ordered by start date and starting at `1`. ' \
            'Changes when an iteration in the cadence is added, deleted, or has its dates changed.'
        }
      expose :group_id,
        documentation: {
          type: 'Integer', format: 'int64', example: 1,
          desc: 'ID of the group the iteration belongs to. Projects do not have their own iterations.'
        }
      expose :title,
        documentation: {
          type: 'String', example: 'Iteration I',
          desc: 'Title of the iteration. Null if the iteration has no title, for example, if it was created by ' \
            'automatic scheduling in an iteration cadence.'
        }
      expose :description,
        documentation: {
          type: 'String', example: 'Iteration description',
          desc: 'Description of the iteration. Null if the iteration has no description, for example, if it ' \
            'was created by automatic scheduling in an iteration cadence.'
        }
      expose :state_enum, as: :state,
        documentation: {
          type: 'Integer', example: 1, values: ::Iteration::STATE_ENUM_MAP.values,
          desc: 'State of the iteration: `1` (upcoming), `2` (current), or `3` (closed). An upcoming iteration ' \
            'becomes current on its start date, and an upcoming or current iteration closes after its due date.'
        }
      expose :created_at,
        documentation: {
          type: 'DateTime', example: '2022-01-31T15:10:45.080Z', desc: 'Time the iteration was created.'
        }
      expose :updated_at,
        documentation: {
          type: 'DateTime', example: '2022-01-31T15:10:45.080Z', desc: 'Time the iteration was last updated.'
        }
      expose :start_date, documentation: { type: 'Date', example: '2022-01-01', desc: 'First day of the iteration.' }
      expose :due_date, documentation: { type: 'Date', example: '2022-01-31', desc: 'Last day of the iteration.' }

      expose :web_url,
        documentation: {
          type: 'String',
          example: 'https://gitlab.example.com/groups/gitlab-org/-/iterations/1',
          desc: 'URL of the iteration.'
        } do |iteration, _options|
        Gitlab::UrlBuilder.build(iteration)
      end
    end
  end
end
