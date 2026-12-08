# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::Person, feature_category: :value_stream_management do
  describe 'associations' do
    it 'belongs to a hierarchy' do
      is_expected.to belong_to(:hierarchy)
        .class_name('Workforce::Hierarchy').with_foreign_key(:workforce_hierarchy_id).inverse_of(:people).required
    end

    it { is_expected.to belong_to(:user).optional }

    it 'has many unit memberships' do
      is_expected.to have_many(:unit_memberships)
        .class_name('Workforce::UnitMembership').with_foreign_key(:workforce_person_id).inverse_of(:person)
    end
  end

  describe 'validations' do
    subject { build(:workforce_person) }

    it { is_expected.to validate_presence_of(:external_xid) }
    it { is_expected.to validate_length_of(:external_xid).is_at_most(255) }
  end

  it_behaves_like 'a workforce hierarchy scoped model', :workforce_person

  describe 'uniqueness' do
    let_it_be(:hierarchy) { create(:workforce_hierarchy) }

    it 'rejects a duplicate external xid within a hierarchy' do
      create(:workforce_person, hierarchy: hierarchy, external_xid: 'wd-1')

      expect do
        create(:workforce_person, hierarchy: hierarchy, external_xid: 'wd-1')
      end.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it 'allows the same external xid in a different hierarchy' do
      create(:workforce_person, hierarchy: hierarchy, external_xid: 'wd-1')

      expect do
        create(:workforce_person, hierarchy: create(:workforce_hierarchy), external_xid: 'wd-1')
      end.not_to raise_error
    end

    it 'rejects a second person matched to the same user within a hierarchy' do
      user = create(:user)
      create(:workforce_person, hierarchy: hierarchy, user: user)

      expect do
        create(:workforce_person, hierarchy: hierarchy, user: user)
      end.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it 'allows many unmatched people within a hierarchy' do
      create_list(:workforce_person, 2, :unmatched, hierarchy: hierarchy)

      expect(hierarchy.people.count).to eq(2)
    end
  end

  describe 'attribute minimisation' do
    it 'stores no email' do
      expect(described_class.column_names).to all(exclude('email'))
    end

    it 'exposes no manager link or ancestry path' do
      expect(described_class.column_names).not_to include('manager_external_xid', 'traversal_ids')
    end
  end

  describe 'matching scopes' do
    let_it_be(:hierarchy) { create(:workforce_hierarchy) }
    let_it_be(:user) { create(:user) }
    let_it_be(:matched) { create(:workforce_person, hierarchy: hierarchy, user: user) }
    let_it_be(:unmatched) { create(:workforce_person, :unmatched, hierarchy: hierarchy) }

    it { expect(described_class.matched(hierarchy)).to contain_exactly(matched) }
    it { expect(described_class.unmatched(hierarchy)).to contain_exactly(unmatched) }
    it { expect(described_class.for_user(hierarchy, user)).to contain_exactly(matched) }
  end

  describe '.count_by_hierarchy' do
    let_it_be(:hierarchy) { create(:workforce_hierarchy) }
    let_it_be(:other_hierarchy) { create(:workforce_hierarchy) }
    let_it_be(:empty_hierarchy) { create(:workforce_hierarchy) }
    let_it_be(:matched) { create(:workforce_person, :matched, hierarchy: hierarchy) }
    let_it_be(:unmatched) { create(:workforce_person, hierarchy: hierarchy) }
    let_it_be(:other_person) { create(:workforce_person, hierarchy: other_hierarchy) }

    it 'counts the people of each hierarchy in the relation' do
      hierarchies = [hierarchy, other_hierarchy, empty_hierarchy]

      expect(described_class.in_hierarchy(hierarchies).count_by_hierarchy)
        .to eq(hierarchy.id => 2, other_hierarchy.id => 1)
      expect(described_class.matched(hierarchies).count_by_hierarchy).to eq(hierarchy.id => 1)
    end
  end

  describe '.in_unit_subtree' do
    let_it_be(:hierarchy) { create(:workforce_hierarchy) }
    let_it_be(:company) { create(:workforce_unit, hierarchy: hierarchy) }
    let_it_be(:engineering) { create(:workforce_unit, parent: company) }
    let_it_be(:backend) { create(:workforce_unit, parent: engineering) }
    let_it_be(:sales) { create(:workforce_unit, parent: company) }
    let_it_be(:cost_center) { create(:workforce_unit, hierarchy: hierarchy, unit_type: 'cost_center') }

    let_it_be(:ceo) { create(:workforce_unit_membership, unit: company).person }
    let_it_be(:director) { create(:workforce_unit_membership, unit: engineering).person }
    let_it_be(:engineer) { create(:workforce_unit_membership, unit: backend).person }
    let_it_be(:seller) { create(:workforce_unit_membership, unit: sales).person }
    let_it_be(:without_unit) { create(:workforce_person, hierarchy: hierarchy) }

    before_all do
      create(:workforce_unit_membership, unit: cost_center, person: engineer)
    end

    it 'returns the members of the unit and of its descendant units' do
      expect(described_class.in_unit_subtree(engineering)).to contain_exactly(director, engineer)
    end

    it 'returns only the members of a leaf unit' do
      expect(described_class.in_unit_subtree(sales)).to contain_exactly(seller)
    end

    it 'returns every member of the tree for its root' do
      expect(described_class.in_unit_subtree(company)).to contain_exactly(ceo, director, engineer, seller)
    end

    it 'returns the members of a unit of another type' do
      expect(described_class.in_unit_subtree(cost_center)).to contain_exactly(engineer)
    end

    it 'excludes the members of a unit of another type whose path runs through the subtree' do
      mistyped = create(:workforce_unit, hierarchy: hierarchy, unit_type: 'cost_center')
      mistyped.update_columns(traversal_ids: engineering.traversal_ids + [mistyped.id])
      create(:workforce_unit_membership, unit: mistyped, person: without_unit)

      expect(described_class.in_unit_subtree(engineering)).to contain_exactly(director, engineer)
    end

    it 'excludes a person of another tenant linked to a unit of the subtree' do
      outsider = create(:workforce_person)
      # Bypasses the model, which rejects a membership that links two tenants.
      Workforce::UnitMembership.insert!({
        workforce_hierarchy_id: hierarchy.id, group_id: hierarchy.group_id,
        workforce_person_id: outsider.id, workforce_unit_id: sales.id, unit_type: 'supervisory'
      })

      expect(described_class.in_unit_subtree(sales)).to contain_exactly(seller)
    end

    it 'excludes the members of another tenant whose unit path is planted inside the subtree' do
      intruder_unit = create(:workforce_unit, hierarchy: create(:workforce_hierarchy, :instance_level))
      intruder_unit.update_columns(traversal_ids: company.traversal_ids + [intruder_unit.id])
      create(:workforce_unit_membership, unit: intruder_unit)

      expect(described_class.in_unit_subtree(company)).to contain_exactly(ceo, director, engineer, seller)
    end
  end

  describe 'tenant isolation' do
    let_it_be(:hierarchy) { create(:workforce_hierarchy) }
    let_it_be(:other_hierarchy) { create(:workforce_hierarchy, :instance_level) }
    let_it_be(:user) { create(:user) }

    let_it_be(:unmatched) { create(:workforce_person, :unmatched, hierarchy: hierarchy, external_xid: 'shared-xid') }
    let_it_be(:matched) { create(:workforce_person, hierarchy: hierarchy, user: user) }

    # Same external identifier and same matched user as people in the first tenant.
    let_it_be(:intruder) do
      create(:workforce_person, hierarchy: other_hierarchy, user: user, external_xid: 'shared-xid')
    end

    let_it_be(:unmatched_intruder) { create(:workforce_person, :unmatched, hierarchy: other_hierarchy) }

    it 'resolves a matched user to exactly one person within a tenant' do
      expect(described_class.for_user(hierarchy, user)).to contain_exactly(matched)
      expect(described_class.for_user(other_hierarchy, user)).to contain_exactly(intruder)
    end

    it 'excludes the other tenant from a matched read' do
      expect(described_class.matched(hierarchy)).to contain_exactly(matched)
    end

    it 'excludes the other tenant from an unmatched read' do
      expect(described_class.unmatched(hierarchy)).to contain_exactly(unmatched)
    end

    it 'excludes the other tenant from a reverse lookup by user' do
      expect(described_class.for_user(hierarchy, user)).to contain_exactly(matched)
    end
  end

  describe 'sync writes' do
    let_it_be(:hierarchy) { create(:workforce_hierarchy) }
    let_it_be(:other_hierarchy) { create(:workforce_hierarchy) }
    let_it_be(:user) { create(:user) }
    let_it_be_with_reload(:person) { create(:workforce_person, hierarchy: hierarchy, user: user, external_xid: '1') }
    let_it_be_with_reload(:other_person) do
      create(:workforce_person, hierarchy: other_hierarchy, user: user, external_xid: '1')
    end

    describe '.sync_state' do
      it 'returns the people of the hierarchy only' do
        expect(described_class.sync_state(hierarchy)).to eq('1' => [person.id, user.id])
      end

      it 'reads every person across batches whose external_xid order differs from id order', :aggregate_failures do
        stub_const("Workforce::SyncWritable::SYNC_BATCH_SIZE", 2)
        others = %w[9 100 10 2].map { |xid| create(:workforce_person, hierarchy: hierarchy, external_xid: xid) }
        %w[9 100 10 2].each { |xid| create(:workforce_person, hierarchy: other_hierarchy, external_xid: xid) }

        state = nil
        recorder = ActiveRecord::QueryRecorder.new { state = described_class.sync_state(hierarchy) }

        expect(state)
          .to eq({ '1' => [person.id, user.id] }.merge(others.to_h { |other| [other.external_xid, [other.id, nil]] }))
        expect(recorder.log.grep(/SELECT "workforce_people"."external_xid", "workforce_people"."id"/).size).to eq(3)
      end
    end

    describe '.unlink_users' do
      it 'clears the links of the given people in the hierarchy only', :aggregate_failures do
        described_class.unlink_users(hierarchy, [person.id, other_person.id])

        expect(person.reload.user_id).to be_nil
        expect(other_person.reload.user_id).to eq(user.id)
      end
    end

    describe '.upsert_changed' do
      it 'inserts new people with the tenant of the hierarchy, and returns their ids' do
        written = described_class.upsert_changed(hierarchy, [{ external_xid: '2', user_id: nil }])

        expect(written).to eq('2' => described_class.find_by(external_xid: '2').id)

        expect(described_class.in_hierarchy(hierarchy).find_by(external_xid: '2'))
          .to have_attributes(user_id: nil, group_id: hierarchy.group_id, organization_id: nil)
      end

      it 'updates a person whose user changed, in the hierarchy only', :aggregate_failures do
        new_user = create(:user)

        described_class.upsert_changed(hierarchy, [{ external_xid: '1', user_id: new_user.id }])

        expect(person.reload.user_id).to eq(new_user.id)
        expect(other_person.reload.user_id).to eq(user.id)
      end

      it 'does not write an unchanged person' do
        expect { described_class.upsert_changed(hierarchy, [{ external_xid: '1', user_id: user.id }]) }
          .not_to change { person.reload.updated_at }
      end
    end

    describe '.delete_ids' do
      it 'deletes the given people in the hierarchy only' do
        expect { described_class.delete_ids(hierarchy, [person.id, other_person.id]) }
          .to change { described_class.where(id: [person.id, other_person.id]).pluck(:id) }.to([other_person.id])
      end
    end
  end
end
