# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::DependencyFirewall::AuditBypassesService, feature_category: :dependency_firewall do
  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user, :project_bot) }
  let_it_be(:access_token) { create(:personal_access_token, user: user) }
  let_it_be(:security_policy) do
    create(:security_policy, :dependency_firewall_policy, name: 'Block policy', linked_projects: [project],
      content: policy_content(users: [{ id: user.id }], access_tokens: [{ id: access_token.id }]))
  end

  let(:current_user) { user }
  let(:operation) { Security::DependencyFirewall::EnforcementService::PACKAGE_DOWNLOAD }
  let(:purl) { 'pkg:npm/lodash@4.17.21' }
  let(:results) do
    [{ action: :allowed, reason: reason, policy_name: 'Block policy', security_policy: security_policy }]
  end

  subject(:execute) do
    described_class.new(project, current_user: current_user, results: results, purl: purl,
      operation: operation, session_id: 'session-1').execute
  end

  def policy_content(bypass_settings)
    { name: 'Block policy', enabled: true, enforcement_type: 'enforced',
      rules: [{ type: 'license', denied: [{ name: 'MIT' }] }], bypass_settings: bypass_settings }
  end

  before do
    allow(Gitlab::Audit::Auditor).to receive(:audit)
  end

  shared_examples 'records the bypass' do |event_name, bypass_details|
    it 'writes the bypass event to the security policy project' do
      execute

      expect(Gitlab::Audit::Auditor).to have_received(:audit).once.with(
        hash_including(
          name: event_name,
          author: user,
          scope: security_policy.security_policy_management_project,
          target: security_policy,
          additional_details: hash_including(
            project_id: project.id,
            security_policy_id: security_policy.id,
            security_policy_name: 'Block policy',
            purl: purl,
            operation: 'package download',
            session_id: 'session-1',
            **bypass_details
          )
        )
      )
    end
  end

  context 'when the result is an access token bypass' do
    let(:reason) { :token_bypassed }

    it_behaves_like 'records the bypass', 'dependency_firewall_access_token_bypass', { bypass_type: :access_token }

    it 'records the ids of the bypassing tokens' do
      execute

      expect(Gitlab::Audit::Auditor).to have_received(:audit).with(
        hash_including(additional_details: hash_including(access_token_ids: [access_token.id]))
      )
    end
  end

  context 'with the real auditor' do
    let(:reason) { :token_bypassed }

    before do
      allow(Gitlab::Audit::Auditor).to receive(:audit).and_call_original
    end

    it 'persists the bypass event in the security policy project', :aggregate_failures do
      expect { execute }.to change { AuditEvents::ProjectAuditEvent.count }.by(1)

      expect(
        AuditEvents::ProjectAuditEvent.where(target_type: 'Security::Policy', target_id: security_policy.id)
          .order(:id).last
      ).to have_attributes(
        project_id: security_policy.security_policy_management_project_id,
        author_id: user.id
      )
    end
  end

  context 'when the result is a user bypass' do
    let(:reason) { :user_bypassed }

    it_behaves_like 'records the bypass', 'dependency_firewall_user_bypass', { bypass_type: :user }

    it 'records the bypassing user' do
      execute

      expect(Gitlab::Audit::Auditor).to have_received(:audit).with(
        hash_including(additional_details: hash_including(user_id: user.id))
      )
    end
  end

  context 'when results include several bypasses and other outcomes' do
    let_it_be(:other_policy) do
      create(:security_policy, :dependency_firewall_policy, name: 'Other policy', policy_index: 1,
        linked_projects: [project], content: policy_content(users: [{ id: user.id }]))
    end

    let(:results) do
      [
        { action: :warned, reason: :evaluation, policy_name: 'Baseline', security_policy: security_policy },
        { action: :allowed, reason: :token_bypassed, policy_name: 'Block policy', security_policy: security_policy },
        { action: :allowed, reason: :user_bypassed, policy_name: 'Other policy', security_policy: other_policy }
      ]
    end

    it 'records one event per bypassed policy and none for the other outcomes', :aggregate_failures do
      execute

      expect(Gitlab::Audit::Auditor).to have_received(:audit).twice
      expect(Gitlab::Audit::Auditor).to have_received(:audit)
        .with(hash_including(name: 'dependency_firewall_access_token_bypass', target: security_policy))
      expect(Gitlab::Audit::Auditor).to have_received(:audit)
        .with(hash_including(name: 'dependency_firewall_user_bypass', target: other_policy))
    end
  end

  context 'when results have no bypass' do
    let(:reason) { :evaluation }

    it 'records nothing' do
      execute

      expect(Gitlab::Audit::Auditor).not_to have_received(:audit)
    end
  end

  context 'when auditing one bypass raises' do
    let_it_be(:other_policy) do
      create(:security_policy, :dependency_firewall_policy, name: 'Other policy', policy_index: 1,
        linked_projects: [project], content: policy_content(users: [{ id: user.id }]))
    end

    let(:error) { StandardError.new('audit failed') }
    let(:results) do
      [
        { action: :allowed, reason: :user_bypassed, policy_name: 'Block policy', security_policy: security_policy },
        { action: :allowed, reason: :user_bypassed, policy_name: 'Other policy', security_policy: other_policy }
      ]
    end

    before do
      allow(Gitlab::Audit::Auditor).to receive(:audit).with(hash_including(target: security_policy)).and_raise(error)
      allow(Gitlab::ErrorTracking).to receive(:track_exception)
    end

    it 'tracks the error and still audits the remaining bypasses', :aggregate_failures do
      expect { execute }.not_to raise_error

      expect(Gitlab::ErrorTracking).to have_received(:track_exception)
        .with(error, project_id: project.id, security_policy_id: security_policy.id)
      expect(Gitlab::Audit::Auditor).to have_received(:audit).with(hash_including(target: other_policy))
    end
  end
end
