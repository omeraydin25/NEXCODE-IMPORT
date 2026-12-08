# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::ConflictedSettings, feature_category: :security_policy_management do
  let(:path) { 'project.settings.request_access_enabled' }

  def policy(id, expected = nil, mode: 'enforce', action_types: ['set_setting'], details: :declared)
    Govern::PolicyEngine::DecidedPolicy.new(
      id: id, organization_id: 1, name: "Policy #{id}", mode: mode, version: 1, namespace_id: nil,
      trigger_type: 'project.after_create', action_types: action_types,
      violation_details: details == :declared ? [{ path: path, expected: expected }] : details
    )
  end

  def conflicts(*policies)
    described_class.for(policies: policies)
  end

  it 'conflicts a setting two enforce policies declare different values for, naming each demand' do
    expect(conflicts(policy(1, false), policy(2, true)))
      .to eq('request_access_enabled' => { 1 => false, 2 => true })
  end

  it 'counts every policy, so a compliant one demands its declared values too' do
    expect(conflicts(policy(1, 'never'), policy(2, 'always'), policy(3, 'never')))
      .to eq('request_access_enabled' => { 1 => 'never', 2 => 'always', 3 => 'never' })
  end

  it 'reads the values the decision laid over the declared ones, and no demand from a path-only entry' do
    source = { id: 2, organization_id: 1, name: 'Policy 2', mode: 'enforce', version: 1, namespace_id: nil,
               actions: [{ 'type' => 'set_setting' }], violation_details: [{ path: path, expected: 5 }] }
    decision = { policy_id: 2,
                 violation_details: [{ path: path, expected: 8 }, { path: 'project.settings.squash_option' }] }
    laid_over = Govern::PolicyEngine::DecidedPolicy.from_decision(decision, source: source,
      trigger_type: 'project.after_create')
    other = policy(1, details: [{ path: path, expected: 5 }, { path: 'project.settings.squash_option', expected: 'x' }])

    expect(conflicts(other, laid_over)).to eq('request_access_enabled' => { 1 => 5, 2 => 8 })
  end

  it 'does not conflict when the policies agree' do
    expect(conflicts(policy(1, false), policy(2, false))).to be_empty
  end

  it 'does not conflict numeric values that differ only in type' do
    expect(conflicts(policy(1, 1), policy(2, 1.0))).to be_empty
  end

  it 'ignores a policy that does not enforce' do
    expect(conflicts(policy(1, false), policy(2, true, mode: 'warn'))).to be_empty
  end

  it 'ignores a policy configured with no write action, which cannot change a value back' do
    expect(conflicts(policy(1, false), policy(2, true, action_types: ['log_audit_trail'])))
      .to be_empty
  end

  it 'keeps settings apart' do
    other = policy(2, true, details: [{ path: 'project.settings.squash_option', expected: 'always' }])

    expect(conflicts(policy(1, false), other)).to be_empty
  end

  it 'ignores a demand without an expected value, which the executor does not write' do
    expect(conflicts(policy(1, false), policy(2, details: [{ path: path }]))).to be_empty
  end

  it 'ignores a demand that names no project setting' do
    other = policy(2, details: [{ path: 'user.settings.request_access_enabled', expected: true }])

    expect(conflicts(policy(1, false), other)).to be_empty
  end

  it 'counts nothing for a policy without violation details' do
    expect(conflicts(policy(1, false), policy(2, details: []))).to be_empty
  end

  it 'counts nothing for a policy stored before declarations existed, whose details are nil' do
    expect(conflicts(policy(1, false), policy(2, details: nil))).to be_empty
  end
end
