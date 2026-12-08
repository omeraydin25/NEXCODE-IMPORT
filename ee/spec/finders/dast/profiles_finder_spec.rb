# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Dast::ProfilesFinder, feature_category: :dynamic_application_security_testing do
  let_it_be(:project1) { create(:project) }
  let_it_be(:project2) { create(:project) }
  let_it_be(:dast_profile1) { create(:dast_profile, project: project1, branch_name: project1.default_branch) }
  let_it_be(:dast_profile2) { create(:dast_profile, project: project2, branch_name: project2.default_branch) }
  let_it_be(:dast_profile3) { create(:dast_profile, project: project1, branch_name: project1.default_branch) }
  let_it_be(:dast_profile_schedule) { create(:dast_profile_schedule, project: project1, dast_profile: dast_profile3) }

  let(:params) { {} }

  subject(:profiles) do
    described_class.new(params).execute
  end

  describe '#execute' do
    it 'returns dast_profiles limited to 100 records' do
      aggregate_failures do
        expect(Dast::Profile).to receive(:limit).with(100).and_call_original

        expect(profiles).to contain_exactly(dast_profile3, dast_profile2, dast_profile1)
      end
    end

    context 'when filtering by id' do
      let(:params) { { id: dast_profile1.id } }

      it 'returns the matching dast_profile' do
        expect(profiles).to contain_exactly(dast_profile1)
      end
    end

    context 'when filtering by project_id' do
      let(:params) { { project_id: project1.id } }

      it 'returns the matching dast_profiles' do
        expect(profiles).to contain_exactly(dast_profile3, dast_profile1)
      end
    end

    context 'when filtering by has_schedule?' do
      let(:params) { { has_dast_profile_schedule: true } }

      context 'when has_dast_profile_schedule is true' do
        it 'returns the dast_profiles with schedule' do
          expect(profiles).to contain_exactly(dast_profile3)
        end
      end
    end

    context 'when filtering by *' do
      let(:params) { { id: dast_profile3.id, project_id: project1.id, has_dast_profile_schedule: true } }

      it 'returns the matching dast_profile' do
        expect(profiles).to contain_exactly(dast_profile3)
      end
    end

    context 'when the dast_profile does not exist' do
      let(:params) { { project_id: 0 } }

      it 'returns an empty relation' do
        expect(profiles).to be_empty
      end
    end

    context 'when sorting' do
      it 'orders by id desc by default' do
        expect(profiles).to be_sorted(:id, :desc)
      end
    end
  end
end
