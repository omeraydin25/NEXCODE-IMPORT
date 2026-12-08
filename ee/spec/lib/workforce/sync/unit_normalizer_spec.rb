# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::Sync::UnitNormalizer, feature_category: :value_stream_management do
  describe '.call' do
    subject(:result) { described_class.call(rows, person_xids: person_xids) }

    let(:row_class) do
      Struct.new(:row_number, :external_id, :name, :parent_external_id, :manager_external_ids, keyword_init: true)
    end

    let(:person_xids) { Set['100001', '100002', '100009', '100012'] }
    let(:units) { result.first }
    let(:defects) { result.last }

    def row(row_number, external_id, parent = nil, **attributes)
      row_class.new(row_number: row_number, external_id: external_id, name: "Unit #{external_id}",
        parent_external_id: parent, manager_external_ids: [], **attributes)
    end

    def defect(reason, **locator)
      { subject_kind: :workforce_unit, reason: reason, **locator }
    end

    def tree
      units.to_h { |unit| [unit.external_xid, [unit.parent_xid, unit.depth]] }
    end

    context 'with a valid tree' do
      let(:rows) do
        [
          row(1, 'SUP_ORG_0003', 'SUP_ORG_0002'),
          row(2, 'SUP_ORG_0001', nil, manager_external_ids: ['100001']),
          row(3, 'SUP_ORG_0005', 'SUP_ORG_0003', manager_external_ids: %w[100012 100009]),
          row(4, 'SUP_ORG_0002', 'SUP_ORG_0001', manager_external_ids: ['100002'])
        ]
      end

      it 'returns the units root to leaf, with no defects', :aggregate_failures do
        expect(units.map(&:external_xid)).to eq(%w[SUP_ORG_0001 SUP_ORG_0002 SUP_ORG_0003 SUP_ORG_0005])
        expect(units.first).to have_attributes(row_number: 2, name: 'Unit SUP_ORG_0001', parent_xid: nil,
          manager_xid: '100001', depth: 0)
        expect(units.map(&:depth)).to eq([0, 1, 2, 3])
        expect(defects).to be_empty
      end

      it 'chooses the lowest of several managers' do
        expect(units.last.manager_xid).to eq('100009')
      end
    end

    context 'with no rows' do
      let(:rows) { [] }

      it 'accepts them' do
        expect(result).to eq([[], []])
      end
    end

    context 'with a unit without a manager' do
      let(:rows) { [row(1, 'SUP_ORG_0001')] }

      it 'keeps it without a defect', :aggregate_failures do
        expect(units.first.manager_xid).to be_nil
        expect(defects).to be_empty
      end
    end

    context 'with a manager who is not among the people' do
      let(:rows) { [row(1, 'SUP_ORG_0001', nil, manager_external_ids: %w[100099])] }

      it 'keeps the unit without a manager, with a defect', :aggregate_failures do
        expect(units.first.manager_xid).to be_nil
        expect(defects).to contain_exactly(defect(:manager_not_found, row_number: 1, external_xid: 'SUP_ORG_0001'))
      end
    end

    context 'with several managers, the lowest of them not among the people' do
      let(:rows) { [row(1, 'SUP_ORG_0001', nil, manager_external_ids: %w[100099 100012 100009])] }

      it 'chooses the lowest manager who is among the people, without a defect', :aggregate_failures do
        expect(units.first.manager_xid).to eq('100009')
        expect(defects).to be_empty
      end
    end

    context 'with several managers, none among the people' do
      let(:rows) { [row(1, 'SUP_ORG_0001', nil, manager_external_ids: %w[100098 100099])] }

      it 'keeps the unit without a manager, with one defect', :aggregate_failures do
        expect(units.first.manager_xid).to be_nil
        expect(defects).to contain_exactly(defect(:manager_not_found, row_number: 1, external_xid: 'SUP_ORG_0001'))
      end
    end

    context 'with a row without an organization identifier' do
      let(:rows) { [row(1, 'SUP_ORG_0001'), row(2, nil)] }

      it 'leaves it out with a defect located by row number', :aggregate_failures do
        expect(units.map(&:external_xid)).to eq(%w[SUP_ORG_0001])
        expect(defects).to contain_exactly(defect(:missing_identifier, row_number: 2))
      end
    end

    context 'with an organization identifier longer than 255 characters' do
      let(:rows) { [row(1, 'S' * 256)] }

      it 'rejects the report without the identifier in the message' do
        expect { result }.to raise_error(Workforce::Sync::ReportInvalid) { |error|
          expect(error.report).to eq(:workforce_units)
          expect(error.message).not_to include('S' * 256)
        }
      end
    end

    context 'with a duplicated organization identifier' do
      let(:rows) { [row(1, 'SUP_ORG_0001'), row(2, 'SUP_ORG_0002'), row(3, 'SUP_ORG_0001')] }

      it 'leaves out every copy', :aggregate_failures do
        expect(units.map(&:external_xid)).to eq(%w[SUP_ORG_0002])
        expect(defects).to contain_exactly(
          defect(:duplicate_identifier, row_number: 1, external_xid: 'SUP_ORG_0001'),
          defect(:duplicate_identifier, row_number: 3, external_xid: 'SUP_ORG_0001')
        )
      end
    end

    context 'with a unit without a name' do
      let(:rows) { [row(1, 'SUP_ORG_0001', nil, name: nil)] }

      it 'leaves it out with a defect', :aggregate_failures do
        expect(units).to be_empty
        expect(defects).to contain_exactly(defect(:missing_name, row_number: 1, external_xid: 'SUP_ORG_0001'))
      end
    end

    context 'with a unit name longer than 255 characters' do
      let(:rows) { [row(1, 'SUP_ORG_0001', nil, name: 'n' * 256), row(2, 'SUP_ORG_0002', nil, name: 'n' * 255)] }

      it 'leaves it out with a defect', :aggregate_failures do
        expect(units.map(&:external_xid)).to eq(%w[SUP_ORG_0002])
        expect(defects).to contain_exactly(defect(:value_too_long, row_number: 1, external_xid: 'SUP_ORG_0001'))
      end
    end

    context 'with a parent that is not in the report' do
      let(:rows) { [row(1, 'SUP_ORG_0001'), row(2, 'SUP_ORG_0002', 'SUP_ORG_9999'), row(3, 'TEAM', 'SUP_ORG_0002')] }

      it 'makes the unit a root, with a defect naming the parent', :aggregate_failures do
        expect(tree).to eq('SUP_ORG_0001' => [nil, 0], 'SUP_ORG_0002' => [nil, 0], 'TEAM' => ['SUP_ORG_0002', 1])
        expect(defects).to contain_exactly(
          defect(:parent_not_found, row_number: 2, external_xid: 'SUP_ORG_0002', related_xid: 'SUP_ORG_9999')
        )
      end
    end

    context 'with a parent identifier longer than 255 characters' do
      let(:rows) { [row(1, 'SUP_ORG_0001', 'S' * 256)] }

      it 'records the defect without the parent identifier' do
        expect(defects).to contain_exactly(
          defect(:parent_not_found, row_number: 1, external_xid: 'SUP_ORG_0001', related_xid: nil)
        )
      end
    end

    context 'with a parent that was left out' do
      let(:rows) { [row(1, 'SUP_ORG_0001', nil, name: nil), row(2, 'SUP_ORG_0002', 'SUP_ORG_0001')] }

      it 'makes the unit a root, with a defect', :aggregate_failures do
        expect(tree).to eq('SUP_ORG_0002' => [nil, 0])
        expect(defects).to include(
          defect(:parent_not_found, row_number: 2, external_xid: 'SUP_ORG_0002', related_xid: 'SUP_ORG_0001')
        )
      end
    end

    context 'with a cycle' do
      # A -> C -> B -> A, with TEAM_X below the cycle and TEAM_Y below TEAM_X.
      let(:rows) do
        [
          row(1, 'A', 'C'), row(2, 'B', 'A'), row(3, 'C', 'B'),
          row(4, 'TEAM_X', 'A'), row(5, 'TEAM_Y', 'TEAM_X'), row(6, 'ROOT')
        ]
      end

      it 'detaches every unit whose parent is part of the cycle', :aggregate_failures do
        expect(tree).to eq(
          'A' => [nil, 0], 'B' => [nil, 0], 'C' => [nil, 0], 'TEAM_X' => [nil, 0], 'ROOT' => [nil, 0],
          'TEAM_Y' => ['TEAM_X', 1]
        )
        expect(defects).to contain_exactly(
          defect(:parent_cycle, row_number: 1, external_xid: 'A'),
          defect(:parent_cycle, row_number: 2, external_xid: 'B'),
          defect(:parent_cycle, row_number: 3, external_xid: 'C'),
          defect(:parent_cycle, row_number: 4, external_xid: 'TEAM_X')
        )
      end
    end

    context 'with a unit that is its own parent' do
      let(:rows) { [row(1, 'A', 'A'), row(2, 'B', 'A')] }

      it 'detaches it and the units below it', :aggregate_failures do
        expect(tree).to eq('A' => [nil, 0], 'B' => [nil, 0])
        expect(defects).to contain_exactly(
          defect(:parent_cycle, row_number: 1, external_xid: 'A'),
          defect(:parent_cycle, row_number: 2, external_xid: 'B')
        )
      end
    end

    context 'with a chain leading into a cycle' do
      # D -> E -> F -> G -> F: only F and G form the cycle.
      let(:rows) { [row(1, 'D', 'E'), row(2, 'E', 'F'), row(3, 'F', 'G'), row(4, 'G', 'F')] }

      it 'detaches the cycle and the unit directly below it only', :aggregate_failures do
        expect(tree).to eq('F' => [nil, 0], 'G' => [nil, 0], 'E' => [nil, 0], 'D' => ['E', 1])
        expect(defects.pluck(:external_xid)).to contain_exactly('E', 'F', 'G')
      end
    end
  end
end
