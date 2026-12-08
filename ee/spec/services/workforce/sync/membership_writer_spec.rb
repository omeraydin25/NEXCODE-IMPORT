# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::Sync::MembershipWriter, feature_category: :value_stream_management do
  let_it_be(:hierarchy) { create(:workforce_hierarchy) }
  let_it_be(:alex) { create(:workforce_person, hierarchy: hierarchy, external_xid: '100001') }
  let_it_be(:sam) { create(:workforce_person, hierarchy: hierarchy, external_xid: '100002') }
  let_it_be(:eng) { create(:workforce_unit, hierarchy: hierarchy, external_xid: 'ENG') }
  let_it_be(:sales) { create(:workforce_unit, hierarchy: hierarchy, external_xid: 'SALES') }

  let(:person_ids) { { '100001' => alex.id, '100002' => sam.id } }
  let(:unit_ids) { { 'ENG' => eng.id, 'SALES' => sales.id } }

  def write(memberships)
    writer = described_class.new(hierarchy, 'supervisory', memberships, person_ids: person_ids, unit_ids: unit_ids)

    writer.upsert.merge(writer.remove)
  end

  def stored
    Workforce::UnitMembership.in_hierarchy(hierarchy).index_by(&:workforce_person_id)
  end

  it 'writes a membership per person, with the tenant and the unit type', :aggregate_failures do
    counts = write('100001' => 'ENG', '100002' => 'SALES')

    expect(stored.transform_values(&:workforce_unit_id)).to eq(alex.id => eng.id, sam.id => sales.id)
    expect(stored.values).to all(have_attributes(unit_type: 'supervisory', group_id: hierarchy.group_id))
    expect(counts).to eq(memberships_joined: 2, memberships_changed: 0, memberships_left: 0)
  end

  it 'writes nothing on a repeat run', :aggregate_failures do
    write('100001' => 'ENG')
    before = Workforce::UnitMembership.in_hierarchy(hierarchy).pluck(:id, :updated_at)

    expect(write('100001' => 'ENG')).to eq(memberships_joined: 0, memberships_changed: 0, memberships_left: 0)
    expect(Workforce::UnitMembership.in_hierarchy(hierarchy).pluck(:id, :updated_at)).to eq(before)
  end

  it 'moves a person to another unit with one update', :aggregate_failures do
    write('100001' => 'ENG')
    id = stored[alex.id].id

    counts = write('100001' => 'SALES')

    expect(stored[alex.id]).to have_attributes(id: id, workforce_unit_id: sales.id)
    expect(counts).to include(memberships_changed: 1)
  end

  it 'removes the membership of a person who has no unit any more', :aggregate_failures do
    write('100001' => 'ENG', '100002' => 'ENG')

    counts = write('100001' => 'ENG')

    expect(stored.keys).to eq([alex.id])
    expect(counts).to include(memberships_left: 1)
  end

  it 'leaves memberships of another unit type alone' do
    cost_center = create(:workforce_unit, hierarchy: hierarchy, unit_type: 'cost_center')
    other = create(:workforce_unit_membership, hierarchy: hierarchy, person: alex, unit: cost_center)

    write({})

    expect(other.reload).to be_present
  end
end
