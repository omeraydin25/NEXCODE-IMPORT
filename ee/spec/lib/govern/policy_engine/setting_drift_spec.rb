# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::SettingDrift, feature_category: :security_policy_management do
  def decision_with(*details)
    { matched: true, reasons: details.map { |detail| { message: 'drift', details: detail } } }
  end

  describe '.setting_for' do
    it 'reads the bare setting out of its dotted path' do
      expect(described_class.setting_for('project.settings.request_access_enabled')).to eq('request_access_enabled')
    end

    it 'is nil for a path that names no project setting', :aggregate_failures do
      expect(described_class.setting_for('project.name')).to be_nil
      expect(described_class.setting_for('group.settings.whatever')).to be_nil
      expect(described_class.setting_for('project.settings.')).to be_nil
      expect(described_class.setting_for('project.settings.visibility.value')).to be_nil
      expect(described_class.setting_for(nil)).to be_nil
    end
  end

  describe '.from_decision' do
    it 'reads every drifted setting out of the fired targets', :aggregate_failures do
      decision = decision_with(
        { 'path' => 'project.settings.request_access_enabled', 'expected' => false, 'actual' => true },
        nil,
        { 'path' => 'project.name', 'expected' => 'x' },
        { 'path' => 'project.settings.resolve_outdated_diff_discussions' }
      )

      drifts = described_class.from_decision(decision)

      expect(drifts.map(&:setting)).to eq(%w[request_access_enabled resolve_outdated_diff_discussions])
      expect(drifts.first).to have_attributes(expected: false, actual: true)
      expect(drifts.last.expected).to be_nil
    end

    it 'is empty for a decision that did not match or carries no reasons', :aggregate_failures do
      expect(described_class.from_decision(decision_with({ 'path' => 'project.settings.s' }).merge(matched: false)))
        .to eq([])
      expect(described_class.from_decision({ matched: true })).to eq([])
      expect(described_class.from_decision({ matched: true, reasons: nil })).to eq([])
    end
  end

  describe '.from_declared' do
    it 'reads each declared setting demand with an expected value, from either key type', :aggregate_failures do
      drifts = described_class.from_declared([
        { path: 'project.settings.a', expected: false },
        { 'path' => 'project.settings.b', 'expected' => 'never' },
        { path: 'project.settings.c' },
        { path: 'project.settings.d', expected: nil },
        { path: 'project.archived', expected: true }
      ])

      expect(drifts.map { |drift| [drift.setting, drift.expected] }).to eq([['a', false], %w[b never]])
    end

    it 'is empty for a policy that declares nothing yet' do
      expect(described_class.from_declared(nil)).to eq([])
    end
  end

  describe '#changed_since_evaluation?' do
    it 'is true only when the setting holds a third value now', :aggregate_failures do
      drift = described_class.from_decision(
        decision_with({ 'path' => 'project.settings.s', 'expected' => false, 'actual' => true })).sole

      expect(drift.changed_since_evaluation?(false)).to be(true)
      expect(drift.changed_since_evaluation?(true)).to be(false)
    end

    it 'is false when the evaluation did not record the actual value' do
      drift = described_class.from_decision(decision_with({ 'path' => 'project.settings.s', 'expected' => false })).sole

      expect(drift.changed_since_evaluation?(true)).to be(false)
    end
  end
end
