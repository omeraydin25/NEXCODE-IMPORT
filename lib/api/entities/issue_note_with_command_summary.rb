# frozen_string_literal: true

module API
  module Entities
    class IssueNoteWithCommandSummary < Note
      expose :summary,
        if: ->(note, _) { note.quick_actions_status&.messages.present? },
        documentation: {
          type: 'String', is_array: true, desc: 'Response messages from quick actions in the note.'
        } do |note|
        note.quick_actions_status.messages
      end
    end
  end
end
