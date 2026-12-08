# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Organizations::HardDeleteService, feature_category: :organization do
  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:organization) { create(:organization) }

  before_all do
    create(:organization_user, :owner, organization: organization, user: user)
  end

  subject(:response) { described_class.new(organization, current_user: user).execute }

  describe '#execute' do
    context 'with rows in every handles_removal_of table' do
      before do
        organization.soft_delete!(transition_user: user)
        hierarchy = create(:workforce_hierarchy, :instance_level, organization: organization)
        person = create(:workforce_person, hierarchy: hierarchy)
        create(:workforce_unit_membership, person: person, unit: create(:workforce_unit, hierarchy: hierarchy))
        create(:workforce_sync_defect, hierarchy: hierarchy)
        create(:organization_linked_group, organization: organization)
        # The hierarchy's integration and the owner make the organization non-empty, which blocks deletion.
        allow(organization).to receive_messages(empty?: true, destroy!: true)
      end

      it_behaves_like 'a service that removes its handles_removal_of rows' do
        let(:removal_service) { described_class.new(organization, current_user: user) }
        let(:removal_parent) { organization }
      end
    end

    context 'with a workforce hierarchy' do
      let(:hierarchy) { create(:workforce_hierarchy, :instance_level, organization: organization) }
      let(:person) { create(:workforce_person, hierarchy: hierarchy) }
      let!(:other_person) { create(:workforce_person) }
      let(:membership) do
        create(:workforce_unit_membership, person: person, unit: create(:workforce_unit, hierarchy: hierarchy))
      end

      let!(:other_membership) do
        create(:workforce_unit_membership, person: other_person,
          unit: create(:workforce_unit, hierarchy: other_person.hierarchy))
      end

      before do
        organization.soft_delete!(transition_user: user)
        membership
        # The hierarchy's integration makes the organization non-empty, which blocks deletion.
        # Removing integrations is not part of the service yet, so emptiness is stubbed.
        allow(organization).to receive_messages(empty?: true, destroy!: true)
      end

      it 'deletes the hierarchy and its rows before the organization' do
        expect(::Workforce::Hierarchy).to receive(:delete_for_tenant)
          .with(organization: organization).ordered.and_call_original
        expect(organization).to receive(:destroy!).ordered

        response

        expect(::Workforce::Hierarchy.exists?(hierarchy.id)).to be(false)
        expect(::Workforce::Person.all).to contain_exactly(other_person)
        expect(::Workforce::Unit.all).to contain_exactly(other_membership.unit)
        expect(::Workforce::UnitMembership.all).to contain_exactly(other_membership)
      end
    end

    context 'for audit events' do
      before do
        stub_licensed_features(admin_audit_log: true)
        organization.soft_delete!(transition_user: user)
        # Avoid the FK constraint between organizations and organization_users;
        # cascade cleanup is out of scope for the initial service plumbing.
        allow(organization).to receive(:destroy!).and_return(true)
      end

      it 'logs an audit event with instance scope' do
        expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
          hash_including(
            name: 'organization_hard_deleted',
            author: user,
            scope: instance_of(::Gitlab::Audit::InstanceScope),
            target: organization,
            message: "Hard deleted organization '#{organization.name}'"
          )
        ).and_call_original

        expect { response }.to change { AuditEventReader.count }.by(1)
      end

      context 'when destroy! raises' do
        before do
          allow(organization).to receive(:destroy!).and_raise(ActiveRecord::RecordNotDestroyed, 'boom')
        end

        it 'does not log an audit event' do
          expect(::Gitlab::Audit::Auditor).not_to receive(:audit)

          expect { response }.to raise_error(ActiveRecord::RecordNotDestroyed)
        end
      end
    end
  end
end
