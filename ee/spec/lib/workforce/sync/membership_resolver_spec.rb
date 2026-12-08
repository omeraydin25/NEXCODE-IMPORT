# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::Sync::MembershipResolver, feature_category: :value_stream_management do
  describe '.call' do
    subject(:result) { described_class.call(people, unit_xids: Set['SUP_ORG_0001', 'SUP_ORG_0002']) }

    let(:memberships) { result.first }
    let(:defects) { result.last }

    def person(row_number, external_xid, unit_xid)
      Workforce::Sync::Normalizer::Person.new(row_number: row_number, external_xid: external_xid,
        supervisory_org_xid: unit_xid)
    end

    def defect(reason, **locator)
      { subject_kind: :membership, reason: reason, **locator }
    end

    context 'with people in known units' do
      let(:people) { [person(1, '100001', 'SUP_ORG_0001'), person(2, '100002', 'SUP_ORG_0002')] }

      it 'links each person to their unit' do
        expect(result).to eq([{ '100001' => 'SUP_ORG_0001', '100002' => 'SUP_ORG_0002' }, []])
      end
    end

    context 'with a person without a unit' do
      let(:people) { [person(1, '100001', 'SUP_ORG_0001'), person(2, '100002', nil)] }

      it 'keeps no membership for them, with a defect', :aggregate_failures do
        expect(memberships).to eq('100001' => 'SUP_ORG_0001')
        expect(defects).to contain_exactly(defect(:missing_unit, row_number: 2, external_xid: '100002'))
      end
    end

    context 'with a person in an unknown unit' do
      let(:people) { [person(1, '100001', 'SUP_ORG_9999')] }

      it 'keeps no membership for them, with a defect naming the unit', :aggregate_failures do
        expect(memberships).to be_empty
        expect(defects).to contain_exactly(
          defect(:unit_not_found, row_number: 1, external_xid: '100001', related_xid: 'SUP_ORG_9999')
        )
      end
    end

    context 'with a person in a unit whose identifier is longer than 255 characters' do
      let(:people) { [person(1, '100001', 'S' * 256)] }

      it 'records the defect without the identifier' do
        expect(defects).to contain_exactly(
          defect(:unit_not_found, row_number: 1, external_xid: '100001', related_xid: nil)
        )
      end
    end
  end
end
