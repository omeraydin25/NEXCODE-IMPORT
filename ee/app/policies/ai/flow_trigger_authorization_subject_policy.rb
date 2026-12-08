# frozen_string_literal: true

module Ai
  # Read only: managing an inherited trigger stays on the top-level group.
  class FlowTriggerAuthorizationSubjectPolicy < ::BasePolicy
    condition(:can_read_ai_flow_trigger) { can?(:read_ai_flow_trigger, @subject.flow_trigger) }

    condition(:can_read_ai_catalog_item_consumer_in_project) do
      can?(:read_ai_catalog_item_consumer, @subject.item_consumer_authorization_subject)
    end

    condition(:project_grants_read) { can?(:read_ai_flow_trigger, @subject.project) }

    rule { can_read_ai_flow_trigger }.enable :read_ai_flow_trigger
    rule { can_read_ai_catalog_item_consumer_in_project & project_grants_read }.enable :read_ai_flow_trigger
  end
end
