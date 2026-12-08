# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ai::DapFactory::EnableCheck, :aggregate_failures, feature_category: :dap_triggers do
  using RSpec::Parameterized::TableSyntax

  let(:configuration_class) { Gitlab::Ai::DapFactory::ProjectConfiguration }
  let(:data) { YAML.safe_load_file(File.join(Gitlab::Ai::DapFactory::Definition::DIRECTORY, 'v1.yml')) }
  let(:definition) { Gitlab::Ai::DapFactory::Definition.new(data) }
  let(:stages) { { 'plan' => {}, 'build' => {}, 'review' => {} } }
  let(:plan_approved_status) { nil }
  let(:configuration) { build_configuration(stages, plan_approved_status) }
  let(:enabled_flows) { [] }
  let(:custom_flows_allowed) { true }
  let(:settings) { { enabled: false, locked: false, available: true } }
  let(:project_settings) do
    definition.requires['project_settings'].index_with { described_class::Setting.new(**settings) }
  end

  let(:check) { described_class.new(definition: definition, configuration: configuration) }

  subject(:result) do
    check.execute(enabled_flows: enabled_flows, custom_flows_allowed: custom_flows_allowed,
      project_settings: project_settings)
  end

  def build_configuration(enabled, plan_approved_status)
    stages = configuration_class::STAGES.map do |key|
      next configuration_class::Stage.disabled(key) unless enabled.key?(key)

      options = enabled[key]
      configuration_class::Stage.new(key: key, enabled: true, manual: options.fetch(:manual, false),
        checkpoint: false, flow: options[:flow], mark_merge_requests_ready: false, metadata: nil, status: key)
    end

    configuration_class.new(schema: 2, name: 'Factory', stages: stages, plan_approved_status: plan_approved_status,
      review: nil)
  end

  def codes(messages)
    messages.map { |message| [message.path, message.code] }
  end

  describe '#flows' do
    it 'lists the flows of the enabled Stages that run a flow, once each' do
      expect(check.flows).to contain_exactly(definition.flow('generate_workplan'), definition.flow('developer'),
        definition.flow('relay'))
    end

    context 'when a Stage picks its own flow' do
      let(:stages) { { 'build' => { flow: 42 }, 'review' => { manual: true } } }

      it 'uses that flow, and skips manual Stages' do
        expect(check.flows).to contain_exactly(42, definition.flow('relay'))
      end
    end

    context 'when a trigger only runs with a status' do
      let(:data) { super().deep_merge('triggers' => { 'approved_plan' => { 'flow' => 'relay' } }) }
      let(:stages) { { 'triage' => {} } }

      it 'needs its flow only when the status is set' do
        approved = described_class.new(definition: definition, configuration: build_configuration(stages, 'Approved'))

        expect(check.flows).to contain_exactly(definition.flow('triage'))
        expect(approved.flows).to contain_exactly(definition.flow('triage'), definition.flow('relay'))
      end
    end
  end

  describe '#execute' do
    it 'turns on the foundational flows that are off, and the review settings' do
      expect(result).not_to be_valid
      expect(result.flows_to_enable).to contain_exactly('workplan/v1', 'developer/v1')
      expect(result.settings_to_enable).to match_array(definition.requires['project_settings'])
      expect(codes(result.errors)).to contain_exactly([nil, :flow_not_enabled])
      expect(result.errors.first.message).to include('Software Factory Relay')
    end

    context 'when every flow and setting is on' do
      let(:enabled_flows) { check.flows }
      let(:settings) { { enabled: true, locked: false, available: true } }

      it 'is valid and turns nothing on' do
        expect(result).to be_valid
        expect(result.warnings).to be_empty
        expect(result.flows_to_enable).to be_empty
        expect(result.settings_to_enable).to be_empty
      end
    end

    context 'when the foundational flow of a catalog fallback is registered' do
      let(:stages) { { 'build' => { flow: 'developer/v1' }, 'review' => {} } }

      before do
        allow(Ai::Catalog::FoundationalFlow).to receive(:find_by_reference).and_call_original
        allow(Ai::Catalog::FoundationalFlow).to receive(:find_by_reference).with('relay/v1')
          .and_return(instance_double(Ai::Catalog::FoundationalFlow, foundational_flow_reference: 'relay/v1'))
      end

      it 'turns on the foundational flow instead, and lists each reference once' do
        expect(result).to be_valid
        expect(result.flows_to_enable).to contain_exactly('developer/v1', 'relay/v1')
      end
    end

    context 'when custom flows are turned off for the group' do
      let(:stages) { { 'build' => { flow: 42 } } }
      let(:enabled_flows) { check.flows }
      let(:custom_flows_allowed) { false }

      it 'refuses the catalog fallback, even when it is turned on, and leaves the picked ID to the caller' do
        expect(codes(result.errors)).to contain_exactly([nil, :custom_flows_disabled])
      end
    end

    context 'when a flow the file picks is not turned on or is unknown' do
      let(:stages) { { 'plan' => { flow: 'unknown/v1' }, 'build' => { flow: 42 } } }
      let(:enabled_flows) { [definition.flow('relay')] }

      it 'leaves the error to the project checks' do
        expect(result).to be_valid
        expect(result.flows_to_enable).to be_empty
      end
    end

    context 'when a definition flow is not a foundational flow and has no catalog flow' do
      let(:data) { super().deep_merge('flows' => { 'generate_workplan' => { 'foundational' => 'unknown/v1' } }) }
      let(:stages) { { 'plan' => {} } }

      it 'returns an error' do
        expect(codes(result.errors)).to contain_exactly([nil, :unknown_flow])
      end
    end

    context 'when a review setting cannot be turned on' do
      let(:enabled_flows) { check.flows }

      where(:available, :locked, :code) do
        false | false | :setting_unavailable
        true  | true  | :setting_locked
      end

      with_them do
        let(:settings) { { enabled: false, locked: locked, available: available } }

        it 'warns and does not block' do
          expect(result).to be_valid
          expect(result.warnings.map(&:code).uniq).to contain_exactly(code)
          expect(result.settings_to_enable).to be_empty
        end
      end
    end

    context 'when the Review Stage runs no flow' do
      let(:stages) { { 'build' => {}, 'review' => { manual: true } } }

      it 'does not need the review settings' do
        expect(result.settings_to_enable).to be_empty
        expect(result.warnings).to be_empty
      end
    end
  end
end
