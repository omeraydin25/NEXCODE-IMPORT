# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IncidentManagement::OncallRotation, feature_category: :incident_management do
  let_it_be(:schedule) { create(:incident_management_oncall_schedule) }

  describe '.associations' do
    it { is_expected.to belong_to(:schedule).class_name('OncallSchedule').inverse_of(:rotations) }
    it { is_expected.to belong_to(:project) }
    it { is_expected.to have_many(:participants).order(id: :asc).class_name('OncallParticipant').inverse_of(:rotation) }
    it { is_expected.to have_many(:active_participants).order(id: :asc).class_name('OncallParticipant').inverse_of(:rotation) }
    it { is_expected.to have_many(:users).through(:participants) }
    it { is_expected.to have_many(:participating_users).through(:active_participants).source(:user) }
    it { is_expected.to have_many(:shifts).class_name('OncallShift').inverse_of(:rotation) }

    describe '.active_participants' do
      let(:rotation) { create(:incident_management_oncall_rotation, schedule: schedule) }
      let(:participant) { create(:incident_management_oncall_participant, rotation: rotation) }

      subject { rotation.active_participants }

      it { is_expected.to contain_exactly(participant) }
    end
  end

  describe '.validations' do
    subject(:rotation) { build(:incident_management_oncall_rotation, schedule: schedule, name: 'Test rotation') }

    it { is_expected.to validate_presence_of(:name) }
    it { is_expected.to validate_length_of(:name).is_at_most(200) }
    it { is_expected.to validate_uniqueness_of(:name).scoped_to(:oncall_schedule_id) }
    it { is_expected.to validate_presence_of(:starts_at) }
    it { is_expected.to validate_presence_of(:length) }
    it { is_expected.to validate_numericality_of(:length).only_integer.is_greater_than(0) }
    it { is_expected.to validate_presence_of(:length_unit) }

    context 'when the oncall rotation with the same name exists' do
      before do
        create(:incident_management_oncall_rotation, schedule: schedule, name: 'Test rotation')
      end

      it 'has validation errors' do
        expect(rotation).to be_invalid
        expect(rotation.errors.full_messages.to_sentence).to eq('Name has already been taken')
      end
    end

    describe 'length maximum' do
      using RSpec::Parameterized::TableSyntax

      where(:length_unit, :max, :message) do
        :hours | 8760 | 'Rotation length must be at most 8760 hours'
        :days  | 365  | 'Rotation length must be at most 365 days'
        :weeks | 52   | 'Rotation length must be at most 52 weeks'
      end

      with_them do
        it 'allows the maximum and rejects anything longer', :aggregate_failures do
          rotation.assign_attributes(length_unit: length_unit, length: max)
          expect(rotation).to be_valid

          rotation.length = max + 1
          expect(rotation).to be_invalid
          expect(rotation.errors[:base]).to include(message)
        end
      end

      context 'when a persisted rotation already exceeds the maximum' do
        let(:rotation) { create(:incident_management_oncall_rotation, schedule: schedule, length: 2, length_unit: :days) }

        before do
          # Bypasses validation to mimic rows persisted before the maximum existed.
          rotation.update_columns(length: 400)
          rotation.reload
        end

        it 'stays valid while the length is unchanged' do
          rotation.name = 'Renamed'

          expect(rotation).to be_valid
        end

        it 'is invalid once the length changes' do
          rotation.length = 401

          expect(rotation).to be_invalid
        end

        it 'is invalid once the unit changes' do
          rotation.length_unit = :weeks

          expect(rotation).to be_invalid
        end

        it 'is invalid once an active period is added' do
          rotation.assign_attributes(active_period_start: '08:00', active_period_end: '17:00')

          expect(rotation).to be_invalid
          expect(rotation.errors[:base]).to include('Rotation length must be at most 365 days')
        end

        it 'stays valid when an existing active period is removed' do
          rotation.update_columns(active_period_start: '08:00', active_period_end: '17:00')
          rotation.reload
          rotation.assign_attributes(active_period_start: nil, active_period_end: nil)

          expect(rotation).to be_valid
        end

        it 'stays valid when an existing active period is moved' do
          rotation.update_columns(active_period_start: '08:00', active_period_end: '17:00')
          rotation.reload
          rotation.assign_attributes(active_period_start: '06:00', active_period_end: '15:00')

          expect(rotation).to be_valid
        end
      end
    end

    context 'with ends_at' do
      let(:starts_at) { Time.current }
      let(:ends_at) { 5.days.from_now }

      subject(:rotation) { build(:incident_management_oncall_rotation, schedule: schedule, starts_at: starts_at, ends_at: ends_at) }

      it { is_expected.to be_valid }

      context 'with ends_at before starts_at' do
        let(:ends_at) { 5.days.ago }

        it 'has validation errors' do
          expect(rotation).to be_invalid
          expect(rotation.errors.full_messages.to_sentence).to eq('Ends at must be after start')
        end
      end
    end

    describe 'active period start/end time' do
      context 'missing values' do
        before do
          allow(rotation).to receive(stubbed_field).and_return('08:00')
        end

        context 'start time set' do
          let(:stubbed_field) { :active_period_start }

          it { is_expected.to validate_presence_of(:active_period_end) }
        end

        context 'end time set' do
          let(:stubbed_field) { :active_period_end }

          it { is_expected.to validate_presence_of(:active_period_start) }
        end
      end

      context 'hourly shifts' do
        subject(:rotation) { build(:incident_management_oncall_rotation, schedule: schedule, name: 'Test rotation', length_unit: :hours) }

        it 'raises a validation error if an active period is set' do
          rotation.active_period_start = '08:00'
          rotation.active_period_end = '17:00'

          expect(rotation.valid?).to be(false)
          expect(rotation.errors.full_messages).to include(/Restricted shift times are not available for hourly shifts/)
        end
      end
    end
  end

  describe 'scopes' do
    describe '.in_progress' do
      subject { described_class.in_progress }

      let_it_be(:rotation_1) { create(:incident_management_oncall_rotation, schedule: schedule) }
      let_it_be(:rotation_2) { create(:incident_management_oncall_rotation, schedule: schedule, ends_at: nil) }
      let_it_be(:rotation_3) { create(:incident_management_oncall_rotation, schedule: schedule, starts_at: 1.week.from_now) }
      let_it_be(:rotation_4) { create(:incident_management_oncall_rotation, schedule: schedule, starts_at: 1.week.ago, ends_at: 6.days.ago) }

      it { is_expected.to contain_exactly(rotation_1, rotation_2) }
    end

    describe '.with_active_period' do
      subject { described_class.with_active_period }

      it { is_expected.to be_empty }

      context 'rotation has active period' do
        let(:rotation) { create(:incident_management_oncall_rotation, :with_active_period, schedule: schedule) }

        it { is_expected.to contain_exactly(rotation) }
      end
    end
  end

  describe '.for_project' do
    let_it_be(:schedule_rotation) { create(:incident_management_oncall_rotation, schedule: schedule) }
    let_it_be(:another_rotation) { create(:incident_management_oncall_rotation) }

    subject { described_class.for_project(schedule_rotation.project) }

    it { is_expected.to contain_exactly(schedule_rotation) }
  end

  describe '#shift_generation_bounded?' do
    using RSpec::Parameterized::TableSyntax

    where(:length, :length_unit, :active_period_start, :expected) do
      1    | :weeks | nil     | true
      60   | :weeks | nil     | true
      52   | :weeks | '08:00' | true
      53   | :weeks | '08:00' | false
      366  | :days  | '08:00' | false
      0    | :days  | nil     | false
      -1   | :days  | nil     | false
      nil  | :days  | nil     | false
    end

    with_them do
      subject do
        build_stubbed(
          :incident_management_oncall_rotation,
          length: length,
          length_unit: length_unit,
          active_period_start: active_period_start,
          active_period_end: active_period_start && '17:00'
        ).shift_generation_bounded?
      end

      it { is_expected.to be(expected) }
    end
  end

  describe '#shift_cycle_duration' do
    let_it_be(:rotation) { create(:incident_management_oncall_rotation, schedule: schedule, length: 5, length_unit: :days) }

    subject { rotation.shift_cycle_duration }

    it { is_expected.to eq(5.days) }

    described_class.length_units.each_key do |unit|
      context "with a length unit of #{unit}" do
        let(:rotation) { build(:incident_management_oncall_rotation, schedule: schedule, length_unit: unit) }

        it { is_expected.to be_a(ActiveSupport::Duration) }
      end
    end
  end

  describe '#shifts_per_cycle' do
    let(:rotation) { create(:incident_management_oncall_rotation, schedule: schedule, length: 5, length_unit: length_unit, active_period_start: active_period_start, active_period_end: active_period_end) }
    let(:length_unit) { :weeks }
    let(:active_period_start) { nil }
    let(:active_period_end) { nil }

    subject { rotation.shifts_per_cycle }

    context 'when no shift active period set up' do
      it { is_expected.to eq(1) }
    end

    context 'when hours' do
      let(:length_unit) { :hours }

      it { is_expected.to eq(1) }
    end

    context 'with shift active periods' do
      let(:active_period_start) { '08:00' }
      let(:active_period_end) { '17:00' }

      context 'weeks length unit' do
        let(:length_unit) { :weeks }

        it { is_expected.to eq(35) }
      end

      context 'days length unit' do
        let(:length_unit) { :days }

        it { is_expected.to eq(5) }
      end
    end
  end
end
