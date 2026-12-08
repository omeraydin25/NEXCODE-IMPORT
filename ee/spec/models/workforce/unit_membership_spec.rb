# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::UnitMembership, feature_category: :value_stream_management do
  let_it_be(:hierarchy) { create(:workforce_hierarchy) }
  let_it_be(:unit) { create(:workforce_unit, hierarchy: hierarchy) }
  let_it_be(:person) { create(:workforce_person, hierarchy: hierarchy) }

  describe 'associations' do
    it 'belongs to a hierarchy' do
      is_expected.to belong_to(:hierarchy).class_name('Workforce::Hierarchy')
        .with_foreign_key(:workforce_hierarchy_id).inverse_of(:unit_memberships).required
    end

    it 'belongs to a person' do
      is_expected.to belong_to(:person).class_name('Workforce::Person')
        .with_foreign_key(:workforce_person_id).inverse_of(:unit_memberships).required
    end

    it 'belongs to a unit' do
      is_expected.to belong_to(:unit).class_name('Workforce::Unit')
        .with_foreign_key(:workforce_unit_id).inverse_of(:memberships).required
    end
  end

  describe 'validations' do
    it 'rejects a person from another hierarchy' do
      membership = build(:workforce_unit_membership, unit: unit, person: create(:workforce_person))

      expect(membership).not_to be_valid
      expect(membership.errors[:base]).to include(_('Person and unit must belong to the hierarchy of the membership'))
    end

    it 'rejects a unit from another hierarchy' do
      membership = build(:workforce_unit_membership, hierarchy: hierarchy, person: person,
        unit: create(:workforce_unit))

      expect(membership).not_to be_valid
      expect(membership.errors[:base]).to include(_('Person and unit must belong to the hierarchy of the membership'))
    end
  end

  describe 'unit type' do
    it 'is copied from the unit' do
      membership = create(:workforce_unit_membership, unit: unit, person: person)

      expect(membership.unit_type).to eq('supervisory')
    end

    it 'cannot differ from the type of the unit' do
      membership = create(:workforce_unit_membership, unit: unit, person: person, unit_type: 'cost_center')

      expect(membership.unit_type).to eq('supervisory')
    end

    it 'cannot differ from the type of the unit in the database' do
      # Bypasses the model, as a bulk write does.
      expect do
        described_class.insert!({
          workforce_hierarchy_id: hierarchy.id, group_id: hierarchy.group_id,
          workforce_person_id: person.id, workforce_unit_id: unit.id, unit_type: 'cost_center'
        })
      end.to raise_error(ActiveRecord::InvalidForeignKey)
    end
  end

  # The factory takes the hierarchy of a membership from its unit.
  it_behaves_like 'a workforce hierarchy scoped model', :workforce_unit_membership,
    attributes: ->(hierarchy) { { unit: create(:workforce_unit, hierarchy: hierarchy) } }

  describe 'one unit per type for each person' do
    let_it_be(:other_unit) { create(:workforce_unit, hierarchy: hierarchy) }
    let_it_be(:cost_center) { create(:workforce_unit, hierarchy: hierarchy, unit_type: 'cost_center') }

    before do
      create(:workforce_unit_membership, unit: unit, person: person)
    end

    it 'rejects a second membership of the same type in the model' do
      membership = build(:workforce_unit_membership, unit: other_unit, person: person)

      expect(membership).not_to be_valid
      expect(membership.errors[:unit_type]).to include('has already been taken')
    end

    it 'rejects a second membership of the same type in the database' do
      membership = build(:workforce_unit_membership, unit: other_unit, person: person)
      # Runs the callbacks that copy the type and the sharding key; the save then skips validation.
      membership.validate

      expect { membership.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it 'accepts a membership of a second type' do
      expect { create(:workforce_unit_membership, unit: cost_center, person: person) }
        .to change { described_class.where(workforce_person_id: person).pluck(:unit_type) }
        .from(['supervisory']).to(contain_exactly('supervisory', 'cost_center'))
    end

    it 'accepts another person in the same unit' do
      expect(build(:workforce_unit_membership, unit: unit)).to be_valid
    end
  end

  describe '.in_unit_subtree' do
    let_it_be(:child) { create(:workforce_unit, parent: unit) }
    let_it_be(:sibling) { create(:workforce_unit, hierarchy: hierarchy) }
    let_it_be(:unit_membership) { create(:workforce_unit_membership, unit: unit) }
    let_it_be(:child_membership) { create(:workforce_unit_membership, unit: child) }
    let_it_be(:sibling_membership) { create(:workforce_unit_membership, unit: sibling) }

    it 'returns the memberships of the unit and of its descendants' do
      expect(described_class.in_unit_subtree(unit)).to contain_exactly(unit_membership, child_membership)
    end

    it 'returns only the memberships of a leaf unit' do
      expect(described_class.in_unit_subtree(child)).to contain_exactly(child_membership)
    end

    it 'excludes a membership of another tenant linked to a unit of the subtree' do
      other_hierarchy = create(:workforce_hierarchy)
      # Bypasses the model, which rejects a membership that links two tenants.
      described_class.insert!({
        workforce_hierarchy_id: other_hierarchy.id, group_id: other_hierarchy.group_id,
        workforce_person_id: create(:workforce_person, hierarchy: other_hierarchy).id,
        workforce_unit_id: child.id, unit_type: 'supervisory'
      })

      expect(described_class.in_unit_subtree(child)).to contain_exactly(child_membership)
    end
  end

  describe 'attribute minimisation' do
    it 'stores only the person, the unit and the type' do
      expect(described_class.column_names).to contain_exactly(
        'id', 'workforce_hierarchy_id', 'workforce_person_id', 'workforce_unit_id', 'group_id',
        'organization_id', 'created_at', 'updated_at', 'unit_type'
      )
    end
  end

  describe 'sync writes' do
    let_it_be(:hierarchy) { create(:workforce_hierarchy) }
    let_it_be(:other_hierarchy) { create(:workforce_hierarchy) }
    let_it_be(:unit) { create(:workforce_unit, hierarchy: hierarchy) }
    let_it_be(:other_unit) { create(:workforce_unit, hierarchy: hierarchy) }
    let_it_be_with_reload(:membership) { create(:workforce_unit_membership, hierarchy: hierarchy, unit: unit) }
    let_it_be_with_reload(:other_membership) do
      create(:workforce_unit_membership, unit: create(:workforce_unit, hierarchy: other_hierarchy))
    end

    let(:person_ids) { [membership.workforce_person_id, other_membership.workforce_person_id] }

    describe '.sync_state' do
      it 'returns the memberships of the hierarchy and type only' do
        expect(described_class.sync_state(hierarchy, 'supervisory', person_ids))
          .to eq(membership.workforce_person_id => [membership.id, unit.id])
      end

      it 'reads the memberships of every slice of people', :aggregate_failures do
        stub_const("Workforce::SyncWritable::SYNC_BATCH_SIZE", 1)
        second = create(:workforce_unit_membership, hierarchy: hierarchy, unit: other_unit)
        ids = [membership.workforce_person_id, second.workforce_person_id]
        state = nil

        recorder = ActiveRecord::QueryRecorder.new { state = described_class.sync_state(hierarchy, 'supervisory', ids) }

        expect(state).to eq(membership.workforce_person_id => [membership.id, unit.id],
          second.workforce_person_id => [second.id, other_unit.id])
        expect(recorder.log.grep(/FROM "workforce_unit_memberships"/).size).to eq(2)
      end
    end

    describe '.upsert_changed' do
      it 'inserts a membership with the tenant and the unit type' do
        person = create(:workforce_person, hierarchy: hierarchy)

        described_class.upsert_changed(hierarchy, 'supervisory',
          [{ workforce_person_id: person.id, workforce_unit_id: unit.id }])

        expect(described_class.find_by(workforce_person_id: person.id))
          .to have_attributes(unit_type: 'supervisory', group_id: hierarchy.group_id, workforce_unit_id: unit.id)
      end

      it 'moves a person to another unit' do
        described_class.upsert_changed(hierarchy, 'supervisory',
          [{ workforce_person_id: membership.workforce_person_id, workforce_unit_id: other_unit.id }])

        expect(membership.reload.workforce_unit_id).to eq(other_unit.id)
      end

      it 'does not write an unchanged membership' do
        expect do
          described_class.upsert_changed(hierarchy, 'supervisory',
            [{ workforce_person_id: membership.workforce_person_id, workforce_unit_id: unit.id }])
        end.not_to change { membership.reload.updated_at }
      end
    end
  end
end
