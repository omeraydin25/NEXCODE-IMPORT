# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::ConflictAuditService, feature_category: :security_policy_management do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:actor) { create(:user) }

  let(:policy) { decided_policy(id: 1, name: 'Lock access', namespace_id: group.id) }
  let(:other_policy) { decided_policy(id: 2, name: 'Open access') }

  let(:policies) { { policy.id => policy, other_policy.id => other_policy } }
  let(:conflicted) { { 'request_access_enabled' => { policy.id => false, other_policy.id => true } } }

  def decided_policy(id:, name:, namespace_id: nil)
    Govern::PolicyEngine::DecidedPolicy.new(id: id, organization_id: project.organization_id, name: name,
      mode: 'enforce', version: 1, namespace_id: namespace_id, trigger_type: 'project.scheduled_settings_drift_check')
  end

  subject(:service) do
    described_class.new(subject: project, actor: actor, policies: policies, conflicted: conflicted)
  end

  before do
    stub_licensed_features(audit_events: true, extended_audit_events: true, admin_audit_log: true)
  end

  it 'streams one event for each conflicting policy, in the scope of that policy, and stores none',
    :aggregate_failures do
    expect(::Gitlab::Audit::Auditor).to receive(:audit).with(a_hash_including(
      name: described_class::EVENT_NAME,
      author: actor,
      scope: group,
      target: project,
      message: "Settings enforcement policy 'Lock access' conflicts with other enforce policies, so no value " \
        "is written for: request_access_enabled (this policy demands false, 'Open access' demands true)",
      additional_details: {
        govern_policy_id: policy.id,
        policy_name: 'Lock access',
        policy_version: policy.version,
        trigger: 'project.scheduled_settings_drift_check',
        mode: 'enforce',
        settings: ['request_access_enabled'],
        conflicts: [{
          setting: 'request_access_enabled',
          expected: 'false',
          conflicting_policies: [{ govern_policy_id: other_policy.id, policy_name: 'Open access', expected: 'true' }]
        }]
      }
    )).and_call_original

    # An organization-wide policy has no namespace, so it logs at instance scope.
    expect(::Gitlab::Audit::Auditor).to receive(:audit).with(a_hash_including(
      scope: an_instance_of(::Gitlab::Audit::InstanceScope),
      additional_details: a_hash_including(govern_policy_id: other_policy.id)
    )).and_call_original

    expect { service.execute }
      .to not_change { AuditEvents::GroupAuditEvent.count }
      .and not_change { AuditEvents::InstanceAuditEvent.count }
  end

  context 'when a policy conflicts on several settings with several policies' do
    let(:third_policy) { decided_policy(id: 3, name: 'Squash always') }

    let(:policies) { { policy.id => policy, other_policy.id => other_policy, third_policy.id => third_policy } }
    let(:conflicted) do
      {
        'request_access_enabled' => { policy.id => false, other_policy.id => true, third_policy.id => true },
        'squash_option' => { policy.id => 'never', third_policy.id => 'always' }
      }
    end

    it 'names every setting and every policy that demands another value in the one event of that policy',
      :aggregate_failures do
      events = []
      allow(::Gitlab::Audit::Auditor).to receive(:audit) { |context| events << context }

      service.execute

      expect(events.size).to eq(3)

      event = events.find { |context| context[:additional_details][:govern_policy_id] == policy.id }
      expect(event[:message]).to end_with(
        "request_access_enabled (this policy demands false, 'Open access' demands true, " \
          "'Squash always' demands true); squash_option (this policy demands \"never\", " \
          "'Squash always' demands \"always\")"
      )
      expect(event[:additional_details][:settings]).to eq(%w[request_access_enabled squash_option])
      expect(event[:additional_details][:conflicts].last).to eq(
        setting: 'squash_option',
        expected: '"never"',
        conflicting_policies: [{ govern_policy_id: third_policy.id, policy_name: 'Squash always',
                                 expected: '"always"' }]
      )

      other_event = events.find { |context| context[:additional_details][:govern_policy_id] == other_policy.id }
      expect(other_event[:additional_details][:settings]).to eq(['request_access_enabled'])
      expect(other_event[:message]).to end_with("request_access_enabled (this policy demands true, " \
        "'Lock access' demands false)")
      expect(other_event[:additional_details][:conflicts]).to eq([{
        setting: 'request_access_enabled',
        expected: 'true',
        conflicting_policies: [{ govern_policy_id: policy.id, policy_name: 'Lock access', expected: 'false' }]
      }])
    end
  end

  it 'fails soft: an auditor fault for one policy does not stop the event of the next' do
    expect(::Gitlab::Audit::Auditor).to receive(:audit).with(a_hash_including(scope: group))
      .and_raise(StandardError, 'stream down')
    expect(::Gitlab::Audit::Auditor).to receive(:audit)
      .with(a_hash_including(scope: an_instance_of(::Gitlab::Audit::InstanceScope)))
    expect(::Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)
      .with(an_instance_of(StandardError), govern_policy_id: policy.id, subject_id: project.id)

    service.execute
  end

  context 'without conflicts' do
    let(:conflicted) { {} }

    it 'streams nothing' do
      expect(::Gitlab::Audit::Auditor).not_to receive(:audit)

      service.execute
    end
  end
end
