# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::Sync::UnitWriter, feature_category: :value_stream_management do
  let_it_be(:hierarchy) { create(:workforce_hierarchy) }
  let_it_be(:other_hierarchy) { create(:workforce_hierarchy) }

  let(:tree) { { 'ROOT' => nil, 'ENG' => 'ROOT', 'PLATFORM' => 'ENG', 'SALES' => 'ROOT' } }

  # @param tree [Hash{String => String, nil}] child external_xid => parent external_xid
  def normalize(tree)
    rows = tree.each_with_index.map do |(xid, parent), index|
      Struct.new(:row_number, :external_id, :name, :parent_external_id, :manager_external_ids)
        .new(index + 1, xid, "Unit #{xid}", parent, [])
    end

    Workforce::Sync::UnitNormalizer.call(rows, person_xids: Set.new).first
  end

  def write(tree)
    writer = described_class.new(hierarchy, 'supervisory', normalize(tree))

    writer.upsert.merge(writer.remove)
  end

  def stored
    Workforce::Unit.in_hierarchy(hierarchy).index_by(&:external_xid)
  end

  def expected_path(units, xid)
    unit = units.fetch(xid)
    parent = unit.parent_external_xid

    (parent ? expected_path(units, parent) : []) + [unit.id]
  end

  def expect_valid_tree
    units = stored

    units.each_value do |unit|
      expect(units).to have_key(unit.parent_external_xid) if unit.parent_external_xid
      expect(unit.traversal_ids).to eq(expected_path(units, unit.external_xid))
    end
  end

  describe '#upsert' do
    it 'writes the units with their ancestry paths', :aggregate_failures do
      counts = write(tree)

      expect(stored.transform_values(&:parent_external_xid)).to eq(tree)
      expect_valid_tree
      expect(stored.values.map(&:unit_type)).to all(eq('supervisory'))
      expect(counts).to eq(units_joined: 4, units_changed: 0, units_left: 0)
    end

    it 'gives subtree reads the right units' do
      write(tree)

      expect(Workforce::Unit.subtree_of(stored['ENG']).map(&:external_xid)).to contain_exactly('ENG', 'PLATFORM')
    end

    it 'exposes the id of every unit of the snapshot' do
      write(tree.except('SALES'))
      writer = described_class.new(hierarchy, 'supervisory', normalize(tree))

      writer.upsert

      expect(writer.unit_ids).to eq(stored.transform_values(&:id))
    end

    it 'writes nothing on a repeat run', :aggregate_failures do
      write(tree)
      before = Workforce::Unit.in_hierarchy(hierarchy).pluck(:id, :updated_at)

      expect(write(tree)).to eq(units_joined: 0, units_changed: 0, units_left: 0)
      expect(Workforce::Unit.in_hierarchy(hierarchy).pluck(:id, :updated_at)).to match_array(before)
    end

    it 'moves a subtree to a new parent, with the paths below it', :aggregate_failures do
      write(tree)

      counts = write(tree.merge('ENG' => 'SALES'))

      expect(stored['ENG'].parent_external_xid).to eq('SALES')
      expect_valid_tree
      expect(counts).to include(units_changed: 2)
    end

    it 'swaps a parent and its child' do
      write(tree)

      write(tree.merge('ENG' => 'PLATFORM', 'PLATFORM' => 'ROOT'))

      expect_valid_tree
    end

    it 'updates a renamed unit and a new manager' do
      write(tree)
      units = normalize(tree)
      units.find { |unit| unit.external_xid == 'SALES' }.then do |unit|
        unit.name = 'Sales EMEA'
        unit.manager_xid = '100018'
      end

      described_class.new(hierarchy, 'supervisory', units).upsert

      expect(stored['SALES']).to have_attributes(name: 'Sales EMEA', manager_external_xid: '100018')
    end

    it 'keeps a valid tree after every statement' do
      stub_const("#{described_class}::BATCH_SIZE", 2)
      wide = { 'ROOT' => nil }.merge((1..5).to_h { |n| ["TEAM_#{n}", 'ROOT'] }, 'SUB' => 'TEAM_5')

      %i[upsert_changed append_own_ids delete_ids].each do |method_name|
        allow(Workforce::Unit).to receive(method_name).and_wrap_original do |original, *args|
          original.call(*args).tap do
            units = stored
            expect(units.values.filter_map(&:parent_external_xid)).to all(satisfy { |xid| units.key?(xid) })
          end
        end
      end

      write(wide)
      write(wide.except('TEAM_5', 'SUB').merge('TEAM_1' => 'TEAM_2'))

      expect_valid_tree
    end

    it 'heals a new unit whose own id was not appended, and reads it as empty meanwhile', :aggregate_failures do
      write(tree)
      allow(Workforce::Unit).to receive(:append_own_ids).and_raise(ActiveRecord::StatementInvalid)

      expect { write(tree.merge('NEW' => 'ENG')) }.to raise_error(ActiveRecord::StatementInvalid)
      expect(Workforce::Unit.subtree_of(stored.fetch('NEW'))).to be_empty

      allow(Workforce::Unit).to receive(:append_own_ids).and_call_original
      write(tree.merge('NEW' => 'ENG'))

      expect_valid_tree
      expect(Workforce::Unit.subtree_of(stored.fetch('NEW'))).to contain_exactly(stored.fetch('NEW'))
    end

    it 'leaves units of another hierarchy and type alone', :aggregate_failures do
      other = create(:workforce_unit, hierarchy: other_hierarchy, external_xid: 'ROOT')
      cost_center = create(:workforce_unit, hierarchy: hierarchy, unit_type: 'cost_center', external_xid: 'ROOT')

      write(tree)
      write({})

      expect(other.reload).to be_present
      expect(cost_center.reload).to be_present
    end
  end

  describe '#remove' do
    it 'removes the units that left the report, deepest first', :aggregate_failures do
      write(tree)
      platform_id = stored['PLATFORM'].id
      eng_id = stored['ENG'].id
      expect(Workforce::Unit).to receive(:delete_ids).with(hierarchy, [platform_id, eng_id]).and_call_original

      counts = write(tree.except('ENG', 'PLATFORM'))

      expect(stored.keys).to contain_exactly('ROOT', 'SALES')
      expect(counts).to include(units_left: 2)
    end

    it 'keeps a child whose parent left, as a root' do
      write(tree)

      write(tree.except('ENG'))

      expect(stored['PLATFORM']).to have_attributes(parent_external_xid: nil, traversal_ids: [stored['PLATFORM'].id])
    end
  end
end
