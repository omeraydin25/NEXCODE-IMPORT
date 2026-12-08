# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IncidentManagement::OncallSchedule do
  let_it_be_with_reload(:project) { create(:project) }

  describe '.associations' do
    it { is_expected.to belong_to(:project) }
    it { is_expected.to have_many(:rotations).inverse_of(:schedule) }
    it { is_expected.to have_many(:participants).through(:rotations) }
  end

  describe '.validations' do
    let(:name) { 'Default on-call schedule' }

    subject { build(:incident_management_oncall_schedule, project: project, name: name) }

    it { is_expected.to validate_presence_of(:name) }
    it { is_expected.to validate_length_of(:name).is_at_most(200) }
    it { is_expected.to validate_length_of(:description).is_at_most(1000) }
    it { is_expected.to validate_presence_of(:timezone) }

    describe 'timezone' do
      # Rails 8.1 renamed Europe/Kiev, Asia/Rangoon and America/Godthab in ActiveSupport::TimeZone.all,
      # so both the old and the new identifiers have to stay valid.
      it 'accepts IANA timezone identifiers, including renamed ones' do
        is_expected.to allow_values(
          'UTC', 'Europe/Kiev', 'Europe/Kyiv', 'Asia/Rangoon', 'Asia/Yangon', 'America/Godthab', 'America/Nuuk'
        ).for(:timezone)
      end

      it 'rejects values that are not IANA timezone identifiers' do
        is_expected.not_to allow_values('Invalid/Zone', 'Eastern Time (US & Canada)', 'Kyiv')
          .for(:timezone).with_message('is not included in the list')
      end
    end

    context 'when the oncall schedule with the same name exists' do
      before do
        create(:incident_management_oncall_schedule, project: project, name: name)
      end

      it 'has validation errors' do
        expect(subject).to be_invalid
        expect(subject.errors.full_messages.to_sentence).to eq('Name has already been taken')
      end
    end
  end

  describe 'scopes' do
    let_it_be(:schedule) { create(:incident_management_oncall_schedule, project: project) }
    let_it_be(:other_schedule) { create(:incident_management_oncall_schedule) }

    describe '.for_project' do
      subject { described_class.for_project(project) }

      it { is_expected.to contain_exactly(schedule) }
    end
  end

  it_behaves_like 'AtomicInternalId' do
    let(:internal_id_attribute) { :iid }
    let(:instance) { build(:incident_management_oncall_schedule) }
    let(:scope) { :project }
    let(:scope_attrs) { { project: instance.project } }
    let(:usage) { :incident_management_oncall_schedules }
  end

  describe '.for_iid' do
    let_it_be(:oncall_schedule1) { create(:incident_management_oncall_schedule, project: project) }
    let_it_be(:oncall_schedule2) { create(:incident_management_oncall_schedule, project: project) }

    it 'returns only records with that IID' do
      expect(described_class.for_iid(oncall_schedule1.iid)).to contain_exactly(oncall_schedule1)
    end
  end
end
