# frozen_string_literal: true

module API
  module Entities
    class TaskCompletionStatus < Grape::Entity
      expose :count,
        documentation: {
          type: 'Integer', example: 5,
          desc: 'Total number of task list items in the description. `0` if there are none.'
        }
      expose :completed_count,
        documentation: {
          type: 'Integer', example: 3,
          desc: 'Number of completed task list items in the description. `0` if there are none.'
        }
    end
  end
end
