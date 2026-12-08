# frozen_string_literal: true

module Ai
  # Policy subject only: pairs an inherited group trigger with the project it is read in.
  class FlowTriggerAuthorizationSubject
    attr_reader :flow_trigger, :project

    def initialize(flow_trigger, project)
      @flow_trigger = flow_trigger
      @project = project
    end

    def id
      "#{flow_trigger.id}-#{project.id}"
    end

    def item_consumer_authorization_subject
      flow_trigger.ai_catalog_item_consumer.authorization_subject(project: project)
    end
  end
end
