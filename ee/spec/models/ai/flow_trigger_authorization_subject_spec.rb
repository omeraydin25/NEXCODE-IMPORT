# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowTriggerAuthorizationSubject, feature_category: :dap_triggers do
  let(:project) { build_stubbed(:project) }
  let(:flow_trigger) { build_stubbed(:ai_flow_trigger, :for_inheritance_consumer) }

  subject(:policy_subject) { described_class.new(flow_trigger, project) }

  describe '#id' do
    it 'combines the flow trigger and project ids' do
      expect(policy_subject.id).to eq("#{flow_trigger.id}-#{project.id}")
    end
  end

  describe '#item_consumer_authorization_subject' do
    it 'scopes the item consumer of the trigger to the project' do
      expect(policy_subject.item_consumer_authorization_subject).to have_attributes(
        item_consumer: flow_trigger.ai_catalog_item_consumer, project: project
      )
    end
  end
end
