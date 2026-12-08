# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowTriggerPolicy, feature_category: :dap_triggers do
  let_it_be(:group) { create(:group) }
  let_it_be(:maintainer) { create(:user, maintainer_of: group) }
  let_it_be(:project_trigger) { create(:ai_flow_trigger) }
  let_it_be_with_refind(:group_trigger) { create(:ai_flow_trigger, :for_inheritance_consumer, group: group) }

  describe 'delegation' do
    it { expect(described_class.new(nil, project_trigger)).to delegate_to(::ProjectPolicy) }
    it { expect(described_class.new(nil, group_trigger)).to delegate_to(::GroupPolicy) }
  end

  context 'with a group trigger' do
    subject(:policy) { described_class.new(maintainer, group_trigger) }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
    end

    it 'allows reading and managing the trigger' do
      expect_allowed(
        :read_ai_flow_trigger,
        :create_ai_flow_trigger, :update_ai_flow_trigger, :delete_ai_flow_trigger
      )
    end

    context 'when the inheritance record cannot be read' do
      before do
        NamespaceSetting.find_by(namespace_id: group.id).update!(duo_custom_flows_enabled: false)
      end

      it 'disallows reading and managing the trigger' do
        expect_disallowed(
          :read_ai_flow_trigger,
          :create_ai_flow_trigger, :update_ai_flow_trigger, :delete_ai_flow_trigger
        )
      end
    end
  end
end
