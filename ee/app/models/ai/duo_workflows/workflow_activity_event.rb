# frozen_string_literal: true

module Ai
  module DuoWorkflows
    class WorkflowActivityEvent < ::ApplicationRecord
      include WorkflowLinkable

      self.table_name = :duo_workflows_workflow_activity_events

      # `::Event`, because a bare `Event` here resolves to Ai::DuoWorkflows::Event.
      links_workflow_to :event, class_name: '::Event', inverse_of: false

      enum :link_type, {
        # the activity event was created by an action the flow took
        created: 1
      }, prefix: true
    end
  end
end
