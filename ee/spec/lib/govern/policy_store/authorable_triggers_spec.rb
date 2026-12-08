# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyStore::AuthorableTriggers, feature_category: :security_policy_management do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:organization) { create(:organization) }
  let_it_be(:root_group) { create(:group, organization: organization) }
  let_it_be(:subgroup) { create(:group, parent: root_group, organization: organization) }
  let_it_be(:project) { create(:project, group: subgroup) }

  let(:tool_call) { ::Gitlab::PolicyStore::Triggers::AI_AGENT_TOOL_CALL_REQUESTED }

  describe '.for' do
    it 'returns every trigger when ai_agent_tool_call_policies is enabled' do
      expect(described_class.for(organization)).to eq(::Gitlab::PolicyStore::Triggers::ALL)
    end

    it 'leaves out the tool call trigger when ai_agent_tool_call_policies is disabled' do
      stub_feature_flags(ai_agent_tool_call_policies: false)

      expect(described_class.for(organization).pluck(:id))
        .to eq(::Gitlab::PolicyStore::Triggers::ALL.pluck(:id) - [tool_call])
    end
  end

  describe '.tool_call_enabled?' do
    where(:enabled_for, :container, :expected) do
      ref(:root_group)   | ref(:subgroup)     | true
      ref(:root_group)   | ref(:project)      | true
      ref(:subgroup)     | ref(:subgroup)     | false
      ref(:organization) | ref(:organization) | false
      ref(:root_group)   | ref(:organization) | false
      true               | ref(:organization) | true
    end

    with_them do
      it 'checks the root ancestor, or for an organization that the flag is fully on' do
        stub_feature_flags(ai_agent_tool_call_policies: enabled_for)

        expect(described_class.tool_call_enabled?(container)).to be(expected)
      end
    end
  end
end
