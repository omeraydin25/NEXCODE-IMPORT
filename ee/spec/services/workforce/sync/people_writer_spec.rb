# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::Sync::PeopleWriter, feature_category: :value_stream_management do
  let_it_be(:hierarchy) { create(:workforce_hierarchy) }
  let_it_be(:alex) { create(:user) }
  let_it_be(:sam) { create(:user) }

  def person(external_xid)
    Workforce::Sync::Normalizer::Person.new(row_number: 1, external_xid: external_xid)
  end

  def write(people, matches = {})
    writer = described_class.new(hierarchy, people, matches)

    writer.upsert.merge(writer.remove)
  end

  def state
    Workforce::Person.in_hierarchy(hierarchy).order(:external_xid).pluck(:external_xid, :user_id)
  end

  describe '#upsert and #remove' do
    before do
      write([person('1'), person('2'), person('3')], '1' => alex.id, '2' => sam.id)
    end

    it 'keeps leavers until the remove step, and unlinks them in the upsert step', :aggregate_failures do
      writer = described_class.new(hierarchy, [person('2'), person('4')], '4' => alex.id)

      expect(writer.upsert).to eq(people_joined: 1, people_changed: 1)
      expect(state).to eq([['1', nil], ['2', nil], ['3', nil], ['4', alex.id]])

      expect(writer.remove).to eq(people_left: 2)
      expect(state).to eq([['2', nil], ['4', alex.id]])
    end

    it 'adds, changes and removes people, and counts each', :aggregate_failures do
      counts = write([person('1'), person('2'), person('4')], '1' => alex.id)

      expect(state).to eq([['1', alex.id], ['2', nil], ['4', nil]])
      expect(counts).to eq(people_joined: 1, people_changed: 1, people_left: 1)
    end

    it 'knows the id of every stored person once the upsert step ran, leavers included' do
      writer = described_class.new(hierarchy, [person('2'), person('4')], {})

      writer.upsert

      expect(writer.person_ids).to eq(Workforce::Person.in_hierarchy(hierarchy).pluck(:external_xid, :id).to_h)
    end

    it 'writes nothing when nothing changed' do
      expect(write([person('1'), person('2'), person('3')], '1' => alex.id, '2' => sam.id))
        .to eq(people_joined: 0, people_changed: 0, people_left: 0)
    end

    it 'swaps the users of two people' do
      write([person('1'), person('2'), person('3')], '1' => sam.id, '2' => alex.id)

      expect(state).to eq([['1', sam.id], ['2', alex.id], ['3', nil]])
    end

    it 'moves the user of a leaver to a newcomer' do
      write([person('2'), person('3'), person('4')], '2' => sam.id, '4' => alex.id)

      expect(state).to eq([['2', sam.id], ['3', nil], ['4', alex.id]])
    end

    context 'with more rows than one batch' do
      before do
        stub_const("#{described_class}::BATCH_SIZE", 2)
      end

      it 'writes the three new people in two batches' do
        expect(Workforce::Person).to receive(:upsert_changed).twice.and_call_original

        write([person('1'), person('2'), person('3'), person('4'), person('5'), person('6')],
          '1' => alex.id, '2' => sam.id)
      end

      it 'unlinks and removes the three leavers in two batches each', :aggregate_failures do
        write([person('1'), person('2'), person('3')], '1' => alex.id, '2' => sam.id, '3' => create(:user).id)
        writer = described_class.new(hierarchy, [person('4')], {})
        expect(Workforce::Person).to receive(:unlink_users).twice.and_call_original
        expect(Workforce::Person).to receive(:delete_ids).twice.and_call_original

        writer.upsert
        expect(state).to eq([['1', nil], ['2', nil], ['3', nil], ['4', nil]])

        writer.remove
        expect(state).to eq([['4', nil]])
      end
    end
  end
end
