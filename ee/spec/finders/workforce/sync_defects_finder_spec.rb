# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::SyncDefectsFinder, feature_category: :value_stream_management do
  let_it_be(:hierarchy) { create(:workforce_hierarchy) }
  let_it_be(:group) { hierarchy.group }
  let_it_be(:person_defect) { create(:workforce_sync_defect, hierarchy: hierarchy, subject_kind: :person) }
  let_it_be(:unit_defect) { create(:workforce_sync_defect, hierarchy: hierarchy, subject_kind: :workforce_unit) }
  let_it_be(:other_tenant_defect) { create(:workforce_sync_defect) }

  let(:params) { {} }

  subject(:defects) { described_class.new(group, params).execute }

  it 'returns the defects of the group hierarchy, ordered by id' do
    expect(defects).to eq([person_defect, unit_defect])
  end

  context 'with a subject kind' do
    let(:params) { { subject_kind: 'workforce_unit' } }

    it 'returns only the defects about that kind of record' do
      expect(defects).to contain_exactly(unit_defect)
    end
  end

  context 'when the group has no hierarchy' do
    let_it_be(:group) { create(:group) }

    it { is_expected.to be_empty }
  end
end
