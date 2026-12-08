# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::Impact::Evaluators::Settings, feature_category: :security_policy_management do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:group) { create(:group, organization: organization) }
  let_it_be(:compliant_project) { create(:project, group: group, only_allow_merge_if_pipeline_succeeds: true) }
  let_it_be(:violating_project) { create(:project, group: group, only_allow_merge_if_pipeline_succeeds: false) }

  let(:demands) { [demand('only_allow_merge_if_pipeline_succeeds', true)] }

  subject(:evaluator) { described_class.new(demands) }

  def demand(setting, expected)
    described_class::Demand.new(setting: setting, expected: expected)
  end

  def draft(rules)
    Govern::PolicyEngine::Impact::Draft.build(
      organization_id: organization.id, namespace_id: nil, policy_scope: nil, rules: rules,
      trigger_type: 'project.scheduled_settings_drift_check'
    )
  end

  describe '.from_violation_details' do
    it 'reads each project setting and the value it must hold' do
      details = [{ path: 'project.settings.visibility', expected: 'public' }]

      expect(described_class.from_violation_details(details).violates?(violating_project)).to be(true)
    end

    it 'is nil when a detail names no project setting, rather than an evaluator that skips it' do
      details = [
        { path: 'project.settings.visibility', expected: 'public' },
        { path: 'project.archived', expected: false }
      ]

      expect(described_class.from_violation_details(details)).to be_nil
    end

    it 'is nil when a detail carries no expected value' do
      expect(described_class.from_violation_details([{ path: 'project.settings.visibility' }])).to be_nil
    end

    it 'is nil without details' do
      expect(described_class.from_violation_details([])).to be_nil
    end
  end

  describe '#preloads' do
    it 'asks for what the settings document reads' do
      expect(evaluator.preloads).to eq(Govern::PolicyEngine::ProjectSettingsContext::PRELOAD_ASSOCIATIONS)
    end
  end

  describe '#violates?' do
    it 'reads the same settings document the engine evaluates', :aggregate_failures do
      expect(Govern::PolicyEngine::ProjectSettingsContext).to receive(:settings_for).twice.and_call_original

      expect(evaluator.violates?(violating_project)).to be(true)
      expect(evaluator.violates?(compliant_project)).to be(false)
    end

    context 'with several rules' do
      let(:demands) { [demand('only_allow_merge_if_pipeline_succeeds', true), demand('visibility', 'public')] }

      it 'violates when any rule does' do
        expect(evaluator.violates?(compliant_project)).to be(true)
      end
    end

    context 'for an unsaved policy whose authored strings carry surrounding whitespace' do
      subject(:evaluator) do
        Govern::PolicyEngine::Impact::Evaluators.for(draft([
          { 'type' => 'setting_validation', 'value' => { 'setting' => ' visibility ', 'value' => ' public ' } }
        ]))
      end

      it 'compares the stripped values the store derives', :aggregate_failures do
        expect(evaluator.violates?(compliant_project)).to be(true)
        expect(evaluator.violates?(create(:project, :public, group: group))).to be(false)
      end
    end

    context 'with a stored false, which object.get keeps distinct from an absent key' do
      let(:demands) { [demand('request_access_enabled', true)] }
      let_it_be(:closed_project) { create(:project, group: group, request_access_enabled: false) }

      it 'counts it as a violation' do
        expect(evaluator.violates?(closed_project)).to be(true)
      end
    end

    context 'when the stored value is NULL, which the emitter skips as it skips an absent key' do
      let(:demands) { [demand('remove_source_branch_after_merge', true)] }
      let(:unset_project) do
        create(:project, group: group).tap { |project| project.update_column(:remove_source_branch_after_merge, nil) }
      end

      it 'finds no violation' do
        expect(evaluator.violates?(unset_project)).to be(false)
      end
    end

    context 'when the document does not carry the setting' do
      let(:demands) { [demand('secret_push_protection_enabled', true)] }

      before do
        stub_licensed_features(secret_push_protection: false)
      end

      it 'finds no violation, as the emitted object.get guard would' do
        expect(evaluator.violates?(violating_project)).to be(false)
      end
    end
  end

  describe 'inside an impact run' do
    def run
      Govern::PolicyEngine::Impact::Analysis.new(draft: draft([]), evaluator: evaluator).execute
    end

    it 'does not query once per project for the settings document' do
      control = ActiveRecord::QueryRecorder.new { run }

      create(:project, group: group, only_allow_merge_if_pipeline_succeeds: false)
      create(:project, group: group, only_allow_merge_if_pipeline_succeeds: true)

      expect { run }.not_to exceed_query_limit(control)
    end
  end
end
