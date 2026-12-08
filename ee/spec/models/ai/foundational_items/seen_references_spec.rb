# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FoundationalItems::SeenReferences, feature_category: :duo_agent_platform do
  include_context 'with mocked Foundational Chat Agents'

  subject(:seen_references) { described_class.new(group) }

  let(:group) { build(:group) }
  let(:settings) { group.ai_settings }
  let(:flows) do
    %w[code_review/v1 developer/v1].map do |reference|
      instance_double(::Ai::Catalog::FoundationalFlow, foundational_flow_reference: reference)
    end
  end

  before do
    allow(::Ai::Catalog::FoundationalFlow).to receive(:available_for_group).with(group).and_return(flows)
  end

  describe '#new_flow_references and #new_agent_references' do
    it 'reports nothing as new until the group has saved once' do
      expect(seen_references.new_flow_references).to eq([])
      expect(seen_references.new_agent_references).to eq([])
    end

    context 'when the group saved before some flows and agents appeared' do
      before do
        settings.assign_attributes(
          seen_foundational_flow_references: %w[code_review/v1],
          seen_foundational_agent_references: [foundational_chat_agent_1_ref]
        )
      end

      it 'reports them as new' do
        expect(seen_references.new_flow_references).to eq(%w[developer/v1])
        expect(seen_references.new_agent_references).to eq([foundational_chat_agent_2_ref])
      end

      it 'checks only the flows it is given' do
        expect(seen_references.new_flow_references(%w[code_review/v1])).to eq([])
      end

      context 'when the group readiness card is off' do
        before do
          stub_feature_flags(duo_group_agent_readiness_settings: false)
        end

        it 'reports nothing as new' do
          expect(seen_references.new_flow_references).to eq([])
          expect(seen_references.new_agent_references).to eq([])
        end
      end
    end
  end

  describe '#assign' do
    it 'assigns what the group can use as seen' do
      seen_references.assign(flows: true, agents: true)

      expect(settings.seen_foundational_flow_references).to match_array(%w[code_review/v1 developer/v1])
      expect(settings.seen_foundational_agent_references)
        .to match_array([foundational_chat_agent_1_ref, foundational_chat_agent_2_ref])
    end

    it 'assigns only the lists it is asked for' do
      seen_references.assign(flows: true, agents: false)

      expect(settings.seen_foundational_flow_references).to match_array(%w[code_review/v1 developer/v1])
      expect(settings.seen_foundational_agent_references).to eq([])
    end

    context 'when the group readiness card is off' do
      before do
        stub_feature_flags(duo_group_agent_readiness_settings: false)
      end

      it 'assigns nothing' do
        seen_references.assign(flows: true, agents: true)

        expect(settings.seen_foundational_flow_references).to eq([])
        expect(settings.seen_foundational_agent_references).to eq([])
      end
    end

    context 'when an agent needs Ultimate and the group does not have it' do
      let(:foundational_chat_agent_2) { super().merge(ultimate_only: true) }

      before do
        allow(group).to receive(:licensed_feature_available?).with(:ai_features).and_return(false)
      end

      it 'leaves the agent unseen, so it is new once the group has Ultimate' do
        seen_references.assign(flows: false, agents: true)

        expect(settings.seen_foundational_agent_references).to eq([foundational_chat_agent_1_ref])

        allow(group).to receive(:licensed_feature_available?).with(:ai_features).and_return(true)

        expect(seen_references.new_agent_references).to eq([foundational_chat_agent_2_ref])
      end
    end
  end
end
