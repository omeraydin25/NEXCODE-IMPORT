# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::Unit, feature_category: :value_stream_management do
  describe 'associations' do
    it 'belongs to a hierarchy' do
      is_expected.to belong_to(:hierarchy)
        .class_name('Workforce::Hierarchy').with_foreign_key(:workforce_hierarchy_id).inverse_of(:units).required
    end

    it 'has many memberships' do
      is_expected.to have_many(:memberships)
        .class_name('Workforce::UnitMembership').with_foreign_key(:workforce_unit_id).inverse_of(:unit)
    end
  end

  describe 'validations' do
    subject { build(:workforce_unit) }

    it { is_expected.to validate_presence_of(:external_xid) }
    it { is_expected.to validate_presence_of(:unit_type) }
    it { is_expected.to validate_presence_of(:name) }
    it { is_expected.to validate_length_of(:external_xid).is_at_most(255) }
    it { is_expected.to validate_length_of(:parent_external_xid).is_at_most(255) }
    it { is_expected.to validate_length_of(:manager_external_xid).is_at_most(255) }
    it { is_expected.to validate_length_of(:unit_type).is_at_most(255) }
    it { is_expected.to validate_length_of(:name).is_at_most(255) }
  end

  describe 'unit type' do
    it 'cannot be changed once the unit exists' do
      unit = create(:workforce_unit)

      unit.update!(unit_type: 'cost_center', name: 'Renamed')

      expect(unit.reload).to have_attributes(unit_type: 'supervisory', name: 'Renamed')
    end
  end

  it_behaves_like 'a workforce hierarchy scoped model', :workforce_unit

  describe 'uniqueness' do
    let_it_be(:hierarchy) { create(:workforce_hierarchy) }

    it 'rejects a duplicate external xid within a hierarchy and type' do
      create(:workforce_unit, hierarchy: hierarchy, external_xid: 'org-1')

      expect do
        create(:workforce_unit, hierarchy: hierarchy, external_xid: 'org-1')
      end.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it 'allows the same external xid for another type within a hierarchy' do
      create(:workforce_unit, hierarchy: hierarchy, external_xid: 'org-1')

      expect do
        create(:workforce_unit, hierarchy: hierarchy, external_xid: 'org-1', unit_type: 'cost_center')
      end.not_to raise_error
    end

    it 'allows the same external xid in a different hierarchy' do
      create(:workforce_unit, hierarchy: hierarchy, external_xid: 'org-1')

      expect do
        create(:workforce_unit, hierarchy: create(:workforce_hierarchy), external_xid: 'org-1')
      end.not_to raise_error
    end
  end

  context 'with a tree' do
    let_it_be(:hierarchy) { create(:workforce_hierarchy) }
    let_it_be(:company) { create(:workforce_unit, hierarchy: hierarchy) }
    let_it_be(:engineering) { create(:workforce_unit, parent: company) }
    let_it_be(:backend) { create(:workforce_unit, parent: engineering) }
    let_it_be(:sales) { create(:workforce_unit, parent: company) }

    # A second type in the same hierarchy: its own tree, with its own root.
    let_it_be(:cost_center) { create(:workforce_unit, hierarchy: hierarchy, unit_type: 'cost_center') }
    let_it_be(:cost_center_child) { create(:workforce_unit, parent: cost_center) }

    describe '.of_type' do
      it 'returns only the units of that type' do
        expect(described_class.of_type(hierarchy, 'supervisory'))
          .to contain_exactly(company, engineering, backend, sales)
        expect(described_class.of_type(hierarchy, 'cost_center')).to contain_exactly(cost_center, cost_center_child)
      end
    end

    describe '.roots' do
      it 'returns the units of that type without a parent' do
        expect(described_class.roots(hierarchy, 'supervisory')).to contain_exactly(company)
        expect(described_class.roots(hierarchy, 'cost_center')).to contain_exactly(cost_center)
      end
    end

    describe '.subtree_of' do
      it 'returns the unit and every unit below it' do
        expect(described_class.subtree_of(engineering)).to contain_exactly(engineering, backend)
      end

      it 'returns only the unit for a leaf' do
        expect(described_class.subtree_of(backend)).to contain_exactly(backend)
      end

      it 'returns the whole tree of the type for its root, and no unit of another type' do
        expect(described_class.subtree_of(company)).to contain_exactly(company, engineering, backend, sales)
        expect(described_class.subtree_of(cost_center)).to contain_exactly(cost_center, cost_center_child)
      end

      it 'excludes a unit of another type whose path runs through the subtree' do
        mistyped = create(:workforce_unit, hierarchy: hierarchy, unit_type: 'cost_center')
        mistyped.update_columns(traversal_ids: engineering.traversal_ids + [mistyped.id])

        expect(described_class.subtree_of(engineering)).to contain_exactly(engineering, backend)
      end

      it 'returns nothing for a unit whose path is not written yet' do
        unit = create(:workforce_unit, hierarchy: hierarchy)
        unit.update_columns(traversal_ids: [])

        expect(described_class.subtree_of(unit)).to be_empty
      end

      it 'returns nothing for a new unit that still has its parent path, not the parent subtree' do
        unit = create(:workforce_unit, hierarchy: hierarchy, parent_external_xid: engineering.external_xid)
        unit.update_columns(traversal_ids: engineering.traversal_ids)

        expect(described_class.subtree_of(unit)).to be_empty
      end
    end

    describe '.for_person' do
      let_it_be(:person) { create(:workforce_person, hierarchy: hierarchy) }

      it 'returns one unit per type the person belongs to' do
        create(:workforce_unit_membership, person: person, unit: backend)
        create(:workforce_unit_membership, person: person, unit: cost_center)

        expect(described_class.for_person(person)).to contain_exactly(backend, cost_center)
      end

      it 'returns nothing for a person without a membership' do
        expect(described_class.for_person(person)).to be_empty
      end
    end
  end

  describe 'tenant isolation' do
    let_it_be(:hierarchy) { create(:workforce_hierarchy) }
    let_it_be(:other_hierarchy) { create(:workforce_hierarchy, :instance_level) }

    let_it_be(:root) { create(:workforce_unit, hierarchy: hierarchy, external_xid: 'shared-xid') }
    let_it_be(:child) { create(:workforce_unit, parent: root) }

    # Same external identifier and type, and an ancestry path deliberately planted
    # inside the first tenant's subtree.
    let_it_be(:intruder) do
      unit = create(:workforce_unit, hierarchy: other_hierarchy, external_xid: 'shared-xid')
      unit.update_columns(traversal_ids: root.traversal_ids + [unit.id])
      unit
    end

    it 'excludes the other tenant from a read by type' do
      expect(described_class.of_type(hierarchy, 'supervisory')).to contain_exactly(root, child)
    end

    it 'excludes the other tenant from a roots read' do
      expect(described_class.roots(hierarchy, 'supervisory')).to contain_exactly(root)
    end

    it 'excludes the other tenant from a subtree read' do
      expect(described_class.subtree_of(root)).to contain_exactly(root, child)
    end

    it 'excludes the other tenant from the units of a person' do
      person = create(:workforce_person, hierarchy: hierarchy)
      create(:workforce_unit_membership, person: person, unit: child)
      # A second type, so the planted membership passes the one-unit-per-type index.
      cost_center = create(:workforce_unit, hierarchy: other_hierarchy, unit_type: 'cost_center')
      # Bypasses the model, which rejects a membership that links two tenants.
      Workforce::UnitMembership.insert!({
        workforce_hierarchy_id: other_hierarchy.id, organization_id: other_hierarchy.organization_id,
        workforce_person_id: person.id, workforce_unit_id: cost_center.id, unit_type: 'cost_center'
      })

      expect(described_class.for_person(person)).to contain_exactly(child)
    end

    it 'excludes a membership of the other tenant that links a person and unit of this one' do
      person = create(:workforce_person, hierarchy: hierarchy)
      # Bypasses the model, which rejects a membership whose hierarchy differs from its person's.
      Workforce::UnitMembership.insert!({
        workforce_hierarchy_id: other_hierarchy.id, organization_id: other_hierarchy.organization_id,
        workforce_person_id: person.id, workforce_unit_id: child.id, unit_type: child.unit_type
      })

      expect(described_class.for_person(person)).to be_empty
    end
  end

  describe 'attribute minimisation' do
    it 'stores only the attributes named in the epic' do
      expect(described_class.column_names).to contain_exactly(
        'id', 'workforce_hierarchy_id', 'group_id', 'organization_id', 'created_at', 'updated_at',
        'traversal_ids', 'external_xid', 'parent_external_xid', 'manager_external_xid', 'unit_type', 'name'
      )
    end
  end

  describe 'sync writes' do
    let_it_be(:hierarchy) { create(:workforce_hierarchy) }
    let_it_be(:other_hierarchy) { create(:workforce_hierarchy) }
    let_it_be_with_reload(:unit) { create(:workforce_unit, hierarchy: hierarchy, external_xid: 'ENG') }
    let_it_be_with_reload(:other_unit) { create(:workforce_unit, hierarchy: other_hierarchy, external_xid: 'ENG') }

    describe '.sync_state' do
      it 'returns the units of the hierarchy and type only' do
        create(:workforce_unit, hierarchy: hierarchy, unit_type: 'cost_center')

        expect(described_class.sync_state(hierarchy, 'supervisory')).to eq(
          'ENG' => { id: unit.id, name: unit.name, parent_external_xid: nil, manager_external_xid: nil,
                     traversal_ids: [unit.id] }
        )
      end
    end

    describe '.upsert_changed' do
      let(:row) do
        { external_xid: 'ENG', name: 'Engineering', parent_external_xid: nil, manager_external_xid: '100002',
          traversal_ids: [unit.id] }
      end

      it 'inserts a unit with the tenant and type of the hierarchy, and returns its id' do
        written = described_class.upsert_changed(hierarchy, 'supervisory', [row.merge(external_xid: 'NEW')])

        expect(described_class.find(written.fetch('NEW')))
          .to have_attributes(unit_type: 'supervisory', group_id: hierarchy.group_id, organization_id: nil)
      end

      it 'updates a changed unit and returns it' do
        expect(described_class.upsert_changed(hierarchy, 'supervisory', [row])).to eq('ENG' => unit.id)
        expect(unit.reload).to have_attributes(name: 'Engineering', manager_external_xid: '100002')
      end

      it 'neither writes nor returns an unchanged unit', :aggregate_failures do
        unchanged = row.merge(name: unit.name, manager_external_xid: nil)

        expect { expect(described_class.upsert_changed(hierarchy, 'supervisory', [unchanged])).to eq({}) }
          .not_to change { unit.reload.updated_at }
      end
    end

    describe '.append_own_ids' do
      it 'appends the id to the path of the given units in the hierarchy only', :aggregate_failures do
        described_class.where(id: [unit.id, other_unit.id]).update_all(traversal_ids: [1])

        described_class.append_own_ids(hierarchy, [unit.id, other_unit.id])

        expect(unit.reload.traversal_ids).to eq([1, unit.id])
        expect(other_unit.reload.traversal_ids).to eq([1])
      end
    end
  end
end
