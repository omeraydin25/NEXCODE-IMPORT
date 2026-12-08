# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::PipelineExecutionProjectSchedule, feature_category: :security_policy_management do
  describe 'validations' do
    let(:schedule) { build(:security_pipeline_execution_project_schedule) }

    subject { schedule }

    it { is_expected.to be_valid }
    it { is_expected.to validate_presence_of(:security_policy) }
    it { is_expected.to validate_presence_of(:project) }
    it { is_expected.to validate_presence_of(:cron) }
    it { is_expected.to validate_presence_of(:cron_timezone) }
    it { is_expected.to validate_presence_of(:time_window_seconds) }

    it 'validates time_window_seconds limits' do
      is_expected.to(
        validate_numericality_of(:time_window_seconds)
          .is_greater_than_or_equal_to(10.minutes.to_i)
          .is_less_than_or_equal_to(Security::PipelineExecutionProjectSchedule::MAX_TIME_WINDOW.to_i)
          .only_integer
      )
    end

    context 'when security policy is not a pipeline_execution_schedule_policy' do
      let_it_be(:security_policy) { create(:security_policy, :pipeline_execution_policy) }
      let(:schedule) { build(:security_pipeline_execution_project_schedule, security_policy: security_policy) }

      it { is_expected.not_to be_valid }
    end

    describe 'cron validation' do
      context 'with valid crontab' do
        before do
          schedule.cron = "* * * * *"
        end

        it { is_expected.to be_valid }
      end

      context 'with invalid crontab' do
        before do
          schedule.cron = "a b c d e"
        end

        it { is_expected.to be_invalid }
      end
    end

    describe 'cron timezone validation' do
      context 'with valid cron_timezone' do
        before do
          schedule.cron_timezone = "Europe/Berlin"
        end

        it { is_expected.to be_valid }
      end

      context 'with invalid cron_timezone' do
        before do
          schedule.cron_timezone = "Europe/New_York"
        end

        it { is_expected.to be_invalid }
      end
    end
  end

  describe 'associations' do
    it { is_expected.to belong_to(:project) }
    it { is_expected.to belong_to(:security_policy).class_name('Security::Policy') }
  end

  describe 'scopes' do
    describe '.for_project' do
      let_it_be(:project) { create(:project) }
      let_it_be(:schedule) { create(:security_pipeline_execution_project_schedule, project: project) }
      let_it_be(:other_schedule) { create(:security_pipeline_execution_project_schedule) }

      it 'returns schedules for the given project' do
        expect(described_class.for_project(project)).to contain_exactly(schedule)
      end
    end

    describe '.runnable_schedules' do
      let_it_be_with_reload(:runnable_schedule) { create(:security_pipeline_execution_project_schedule) }
      let_it_be_with_reload(:future_schedule) { create(:security_pipeline_execution_project_schedule) }

      before do
        runnable_schedule.update!(next_run_at: 1.hour.ago)
        future_schedule.update!(next_run_at: 1.hour.from_now)
      end

      it 'returns schedules that are due to run' do
        expect(described_class.runnable_schedules).to contain_exactly(runnable_schedule)
      end
    end

    describe '.ordered_by_next_run_at' do
      let_it_be_with_reload(:monthly_schedule) { create(:security_pipeline_execution_project_schedule) }
      let_it_be_with_reload(:weekly_schedule) { create(:security_pipeline_execution_project_schedule) }
      let_it_be_with_reload(:daily_schedule) { create(:security_pipeline_execution_project_schedule) }
      let_it_be_with_reload(:daily_schedule_2) { create(:security_pipeline_execution_project_schedule) }

      before do
        monthly_schedule.update!(next_run_at: Time.zone.now + 1.month)
        weekly_schedule.update!(next_run_at: Time.zone.now + 1.week)

        # Use the same time for both records to ensure the order by id is correct.
        daily_schedule_time = Time.zone.now + 1.day
        daily_schedule.update!(next_run_at: daily_schedule_time)
        daily_schedule_2.update!(next_run_at: daily_schedule_time)
      end

      it 'returns schedules ordered by next_run_at and id' do
        expect(described_class.ordered_by_next_run_at).to eq(
          [daily_schedule, daily_schedule_2, weekly_schedule, monthly_schedule]
        )
      end
    end

    describe '.including_security_policy_and_project' do
      let_it_be(:schedule_1) { create(:security_pipeline_execution_project_schedule) }
      let_it_be(:schedule_2) { create(:security_pipeline_execution_project_schedule) }

      it 'preloads security_policy and project' do
        recorder = ActiveRecord::QueryRecorder.new do
          schedules = described_class.including_security_policy_and_project

          schedules.each do |schedule|
            schedule.security_policy
            schedule.project
          end
        end

        # 1. Load schedules
        # 2. Load security_policy
        # 3. Load project
        expect(recorder.count).to eq(3)
      end
    end

    describe '.for_policy' do
      let_it_be(:policy) { create(:security_policy, :pipeline_execution_schedule_policy) }
      let_it_be(:schedule) do
        create(:security_pipeline_execution_project_schedule, security_policy: policy)
      end

      let_it_be(:other_schedule) { create(:security_pipeline_execution_project_schedule) }

      it 'returns schedules for the given policy' do
        expect(described_class.for_policy(policy)).to contain_exactly(schedule)
      end
    end
  end

  describe 'callbacks' do
    describe 'update next_run_at on create', time_travel_to: '2024-12-20 00:00:00' do
      let_it_be(:security_policy) { create(:security_policy, :pipeline_execution_schedule_policy) }

      let(:schedule) do
        build(
          :security_pipeline_execution_project_schedule,
          security_policy: security_policy,
          cron: "0 0 * * *",
          time_window_seconds: 3600)
      end

      subject(:save!) { schedule.save! }

      it 'sets next_run_at to at least the next cron time' do
        allow(Random).to receive(:rand).and_return(0)

        save!

        expect(schedule.next_run_at).to eq(Time.zone.now + 1.day)
      end

      it 'bakes random offset into next_run_at within effective_time_window' do
        save!

        base_cron_time = Time.zone.now + 1.day

        expect(schedule.next_run_at).to be >= base_cron_time
        expect(schedule.next_run_at).to be <= base_cron_time + 3600.seconds
      end

      it 'persists next_run_applied_delay' do
        save!

        expect(schedule.next_run_applied_delay).to be_a(Integer)
        expect(schedule.next_run_applied_delay).to be >= 0
        expect(schedule.next_run_applied_delay).to be <= 3600
      end
    end

    describe 'first run time_window distribution when created shortly before trigger' do
      let_it_be(:security_policy) { create(:security_policy, :pipeline_execution_schedule_policy) }

      # Weekly cron: every Friday at 19:00 Singapore time
      let(:cron) { '0 19 * * 5' }
      let(:cron_timezone) { 'Asia/Singapore' }
      let(:time_window_seconds) { 60.hours.to_i } # 216000 seconds

      let(:schedule) do
        build(
          :security_pipeline_execution_project_schedule,
          security_policy: security_policy,
          cron: cron,
          cron_timezone: cron_timezone,
          time_window_seconds: time_window_seconds)
      end

      # Friday 17:00 SGT = 2 hours before 19:00 trigger
      let(:friday_before_trigger) { Time.find_zone('Asia/Singapore').parse('2024-12-20 17:00:00') }

      it 'uses the full time_window for initial creation, not compressed to time until trigger', :aggregate_failures do
        travel_to(friday_before_trigger) do
          cron_parser = Gitlab::Ci::CronParser.new(cron, cron_timezone)
          first_trigger = cron_parser.next_time_from(friday_before_trigger)
          second_trigger = cron_parser.next_time_from(first_trigger)

          expect((first_trigger - friday_before_trigger).to_i).to eq(2.hours.to_i)

          seconds_until_second = (second_trigger - friday_before_trigger).to_i
          expect(time_window_seconds).to be < seconds_until_second

          allow(Random).to receive(:rand).with(time_window_seconds).and_return(time_window_seconds - 1)

          schedule.save!

          expect(schedule.next_run_applied_delay).to eq(time_window_seconds - 1)
          expect(schedule.next_run_at).to eq(first_trigger + (time_window_seconds - 1).seconds)
        end
      end

      it 'caps the window for subsequent runs (schedule_next_run!) to prevent overlap' do
        cron_parser = Gitlab::Ci::CronParser.new(cron, cron_timezone)
        first_trigger = cron_parser.next_time_from(friday_before_trigger)

        travel_to(friday_before_trigger) do
          schedule.save!
        end

        travel_to(first_trigger) do
          next_trigger = cron_parser.next_time_from(first_trigger)
          seconds_until_next = (next_trigger - first_trigger).to_i # 1 week

          expect(time_window_seconds).to be < seconds_until_next

          allow(Random).to receive(:rand).with(time_window_seconds).and_return(1000)

          schedule.schedule_next_run!

          expect(schedule.next_run_applied_delay).to eq(1000)
        end
      end
    end
  end

  context 'with cron schedulable with delay' do
    let(:schedule) { create(:security_pipeline_execution_project_schedule) }

    it_behaves_like 'cron schedulable with delay'
  end

  describe '#ci_content' do
    subject(:ci_content) { build(:security_pipeline_execution_project_schedule).ci_content }

    it 'returns the security policy CI config content' do
      expect(ci_content).to eq(
        'include' => [{ 'project' => 'compliance-project', 'file' => 'compliance-pipeline.yml' }])
    end
  end

  describe '#snoozed?' do
    subject(:snoozed?) { schedule.snoozed? }

    context 'when snoozed_until is nil' do
      let(:schedule) { build(:security_pipeline_execution_project_schedule, snoozed_until: nil) }

      it { is_expected.to be(false) }
    end

    context 'when snoozed_until is in the future' do
      let(:schedule) { build(:security_pipeline_execution_project_schedule, snoozed_until: 1.day.from_now) }

      it { is_expected.to be(true) }
    end

    context 'when snoozed_until is in the past' do
      let(:schedule) { build(:security_pipeline_execution_project_schedule, snoozed_until: 1.day.ago) }

      it { is_expected.to be(false) }
    end
  end

  describe '#policy_management_project' do
    let_it_be(:policy_management_project) { create(:project) }
    let_it_be(:policy_configuration) do
      create(:security_orchestration_policy_configuration,
        security_policy_management_project: policy_management_project)
    end

    let_it_be(:security_policy) do
      create(:security_policy, :pipeline_execution_schedule_policy,
        security_orchestration_policy_configuration: policy_configuration)
    end

    let_it_be(:schedule) do
      create(:security_pipeline_execution_project_schedule, security_policy: security_policy)
    end

    subject(:policy_management_project_result) { schedule.policy_management_project }

    it { is_expected.to eq(policy_management_project) }

    context 'when security_policy association does not exist' do
      it 'returns nil when security_policy is nil' do
        allow(schedule).to receive(:security_policy).and_return(nil)

        expect(policy_management_project_result).to be_nil
      end
    end
  end

  describe '#policy_still_valid?' do
    let_it_be(:policy_management_project) { create(:project) }
    let_it_be(:schedule_project) { create(:project) }
    let_it_be_with_reload(:policy_configuration) do
      create(:security_orchestration_policy_configuration,
        security_policy_management_project: policy_management_project)
    end

    let_it_be_with_reload(:security_policy) do
      create(:security_policy, :pipeline_execution_schedule_policy,
        security_orchestration_policy_configuration: policy_configuration,
        security_policy_management_project: policy_management_project)
    end

    let_it_be_with_reload(:schedule) do
      create(:security_pipeline_execution_project_schedule,
        security_policy: security_policy,
        project: schedule_project)
    end

    let_it_be(:policy_project_link) do
      create(:security_policy_project_link,
        security_policy: security_policy,
        project: schedule_project)
    end

    subject(:policy_still_valid?) { schedule.policy_still_valid? }

    context 'when policy is valid and management projects match' do
      it { is_expected.to be(true) }
    end

    context 'when policy management project has been reassigned' do
      let_it_be(:new_policy_project) { create(:project) }

      before do
        policy_configuration.update!(security_policy_management_project: new_policy_project)
      end

      it { is_expected.to be(false) }
    end

    context 'when policy is disabled' do
      before do
        security_policy.update!(enabled: false)
      end

      it { is_expected.to be(false) }
    end

    context 'when policy is soft-deleted (negative policy_index)' do
      before do
        security_policy.update!(policy_index: -1)
      end

      it { is_expected.to be(false) }
    end

    context 'when policy is no longer linked to the project' do
      before do
        allow(schedule.security_policy).to receive(:linked_to_project?).with(schedule.project).and_return(false)
      end

      it { is_expected.to be(false) }
    end

    context 'when policy configuration is deleted' do
      before do
        allow(schedule.security_policy).to receive(:security_orchestration_policy_configuration).and_return(nil)
      end

      it { is_expected.to be(false) }
    end

    context 'when security_policy is nil' do
      before do
        allow(schedule).to receive(:security_policy).and_return(nil)
      end

      it { is_expected.to be(false) }
    end
  end

  describe '#branches' do
    let_it_be(:project) { create(:project, :repository) }

    let(:security_policy) { build(:security_policy, :pipeline_execution_schedule_policy) }
    let(:schedule) do
      build(:security_pipeline_execution_project_schedule, security_policy: security_policy, project: project)
    end

    subject(:branches) { schedule.branches }

    it { is_expected.to eq(['master']) }

    context 'when security policy content has branches' do
      let(:security_policy) { build(:security_policy, :pipeline_execution_schedule_policy, content: policy_content) }
      let(:branches_content) { %w[branch-1 branch-2] }

      let(:policy_content) do
        {
          content: { include: [{ project: 'compliance-project', file: "compliance-pipeline.yml" }] },
          schedules: [
            { type: "daily", start_time: "00:00", time_window: { value: 4000, distribution: 'random' },
              branches: branches_content }
          ]
        }
      end

      it { is_expected.to eq(branches_content) }

      context 'when the same branch is used twice' do
        let(:branches_content) { %w[branch-1 branch-1] }

        it { is_expected.to eq(%w[branch-1]) }
      end
    end
  end
end
