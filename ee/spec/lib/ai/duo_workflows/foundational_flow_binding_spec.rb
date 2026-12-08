# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::FoundationalFlowBinding, feature_category: :duo_agent_platform do
  describe '.mint_allowed?' do
    subject(:mint_allowed) { described_class.mint_allowed?(workflow_definition, flow_config_id, workflow_id: 1) }

    let(:flow_config_id) { nil }

    before do
      allow(::Gitlab::AppLogger).to receive(:warn)
    end

    shared_examples 'allows the mint without logging' do
      it 'returns true without a warning' do
        expect(mint_allowed).to be(true)
        expect(::Gitlab::AppLogger).not_to have_received(:warn)
      end
    end

    context 'when a flow_config_id resolved' do
      let(:workflow_definition) { 'developer/v1' }
      let(:flow_config_id) { 'developer' }

      it_behaves_like 'allows the mint without logging'
    end

    context 'with a registered foundational flow that resolved no flow_config_id' do
      let(:workflow_definition) { 'developer/v1' }

      it 'refuses the mint and logs it', :aggregate_failures do
        expect(mint_allowed).to be(false)
        expect(::Gitlab::AppLogger).to have_received(:warn).with(
          hash_including(
            Labkit::Fields::DUO_WORKFLOW_DEFINITION => 'developer/v1', Labkit::Fields::DUO_WORKFLOW_ID => 1
          )
        )
      end
    end

    context 'with a catalog item whose foundational flow is no longer registered' do
      let(:workflow_definition) { 'removed_flow/v1' }

      before do
        create(:ai_catalog_flow, :public, foundational_flow_reference: workflow_definition)
      end

      it { is_expected.to be(false) }
    end

    context 'with a foundational chat agent that has no flow version' do
      let(:workflow_definition) { 'duo_planner/v1' }

      it_behaves_like 'allows the mint without logging'
    end

    context 'with a non-foundational definition' do
      let(:workflow_definition) { 'software_development' }

      it_behaves_like 'allows the mint without logging'
    end

    context 'without a definition' do
      let(:workflow_definition) { nil }

      it_behaves_like 'allows the mint without logging'
    end
  end
end
