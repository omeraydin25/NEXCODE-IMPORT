# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::AuditRepositoryChangeService, feature_category: :artifact_registry do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:current_user) { create(:user) }
  let_it_be(:namespace_mapping) do
    create(:artifact_registry_namespace_mapping, organization: organization,
      ar_namespace_id: 'e5f6a7b8-0000-0000-0000-000000000000')
  end

  let(:event_name) { 'artifact_registry_repository_deleted' }
  let(:attributes) do
    -> { { message: 'Deleted Artifact Registry repository my-repo', additional_details: { format: 'maven' } } }
  end

  subject(:execute) do
    described_class.new(
      organization: organization,
      current_user: current_user,
      event_name: event_name,
      repository_name: 'my-repo'
    ).execute(&attributes)
  end

  before do
    stub_licensed_features(audit_events: true, admin_audit_log: true, extended_audit_events: true)
  end

  context 'when the organization has one top-level group' do
    let_it_be(:group) { create(:group, organization: organization) }
    let_it_be(:subgroup) { create(:group, parent: group, organization: organization) }

    it 'writes one event scoped to the group', :aggregate_failures do
      expect { execute }.to change { AuditEvents::GroupAuditEvent.count }.by(1)

      event = AuditEvents::GroupAuditEvent.last
      expect(event.group_id).to eq(group.id)
      expect(event.author_id).to eq(current_user.id)
      expect(event.details).to include(
        event_name: event_name,
        custom_message: 'Deleted Artifact Registry repository my-repo',
        target_details: 'my-repo',
        repository_name: 'my-repo',
        format: 'maven',
        artifact_registry_namespace_id: 'e5f6a7b8-0000-0000-0000-000000000000'
      )
    end
  end

  context 'when the organization has no top-level group' do
    it 'falls back to the instance scope' do
      expect { execute }.to change { AuditEvents::InstanceAuditEvent.count }.by(1)
    end
  end

  context 'when the organization has several top-level groups' do
    before_all do
      create_list(:group, 2, organization: organization)
    end

    it 'falls back to the instance scope' do
      expect { execute }.to change { AuditEvents::InstanceAuditEvent.count }.by(1)
    end
  end

  context 'when building the event attributes fails' do
    let(:attributes) { -> { raise NoMethodError, 'bad repository' } }

    before do
      allow(::Gitlab::ErrorTracking).to receive(:track_exception)
    end

    it 'reports the failure instead of raising and writes no event', :aggregate_failures do
      expect { execute }.not_to change { AuditEvents::InstanceAuditEvent.count }

      expect(::Gitlab::ErrorTracking).to have_received(:track_exception)
        .with(an_instance_of(NoMethodError), hash_including(event_name: event_name))
    end
  end

  context 'when writing the audit event fails' do
    before do
      allow(::Gitlab::Audit::Auditor).to receive(:audit).and_raise(StandardError, 'audit failed')
      allow(::Gitlab::ErrorTracking).to receive(:track_exception)
    end

    it 'reports the failure instead of raising' do
      expect { execute }.not_to raise_error

      expect(::Gitlab::ErrorTracking).to have_received(:track_exception)
        .with(
          an_instance_of(StandardError),
          hash_including(event_name: event_name, organization_id: organization.id, repository_name: 'my-repo')
        )
    end
  end
end
