# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::Sync::Normalizer, feature_category: :value_stream_management do
  describe '.call' do
    subject(:result) { described_class.call(rows) }

    let(:row_class) { Struct.new(:row_number, :external_id, :email, :unit_external_id, keyword_init: true) }
    let(:people) { result.first }
    let(:defects) { result.last }

    def row(row_number, external_id, **attributes)
      row_class.new(
        row_number: row_number,
        external_id: external_id,
        email: "person.#{external_id}@example.com",
        unit_external_id: 'SUP_ORG_0001',
        **attributes
      )
    end

    def defect(reason, **locator)
      { subject_kind: :person, reason: reason, **locator }
    end

    context 'with rows read lazily' do
      let(:rows) { [row(1, '100001'), row(2, nil)].lazy }

      it 'returns every person and defect', :aggregate_failures do
        expect(people.map(&:external_xid)).to eq(%w[100001])
        expect(defects).to contain_exactly(defect(:missing_identifier, row_number: 2))
      end
    end

    context 'with valid rows' do
      let(:rows) do
        [
          row(1, '100001', email: 'Alex.Rivera@Example.com'),
          row(2, '100002', email: nil, unit_external_id: nil)
        ]
      end

      it 'returns the people and no defects', :aggregate_failures do
        expect(people).to contain_exactly(
          have_attributes(row_number: 1, external_xid: '100001', email: 'alex.rivera@example.com',
            supervisory_org_xid: 'SUP_ORG_0001'),
          have_attributes(row_number: 2, external_xid: '100002', email: nil, supervisory_org_xid: nil)
        )
        expect(defects).to be_empty
      end
    end

    context 'with no rows' do
      let(:rows) { [] }

      it 'accepts them' do
        expect(result).to eq([[], []])
      end
    end

    context 'with a row without a worker identifier' do
      let(:rows) { [row(1, '100001'), row(2, nil)] }

      it 'leaves it out with a defect located by row number', :aggregate_failures do
        expect(people.map(&:external_xid)).to eq(%w[100001])
        expect(defects).to contain_exactly(defect(:missing_identifier, row_number: 2))
      end
    end

    context 'with a worker identifier longer than 255 characters' do
      let(:rows) { [row(1, '100001'), row(2, '1' * 256)] }

      it 'rejects the report without the identifier in the message' do
        expect { result }.to raise_error(Workforce::Sync::ReportInvalid) { |error|
          expect(error.report).to eq(:people)
          expect(error.message).not_to include('1' * 256)
        }
      end
    end

    context 'with a duplicated worker identifier' do
      let(:rows) { [row(1, '100001'), row(2, '100002'), row(3, '100001', email: nil)] }

      it 'leaves out every copy', :aggregate_failures do
        expect(people.map(&:external_xid)).to eq(%w[100002])
        expect(defects).to contain_exactly(
          defect(:duplicate_identifier, row_number: 1, external_xid: '100001'),
          defect(:duplicate_identifier, row_number: 3, external_xid: '100001')
        )
      end
    end

    context 'with a worker identifier of exactly 255 characters' do
      let(:rows) { [row(1, '1' * 255)] }

      it 'keeps the person' do
        expect(people.map(&:external_xid)).to eq(['1' * 255])
      end
    end
  end
end
