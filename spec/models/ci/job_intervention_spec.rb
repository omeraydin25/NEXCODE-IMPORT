# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::JobIntervention, feature_category: :continuous_integration do
  let_it_be(:user) { create(:user) }
  let_it_be(:other_user) { create(:user) }
  let_it_be(:build) { create(:ci_build) }

  it_behaves_like 'with STI disabled'

  describe 'associations' do
    it { is_expected.to belong_to(:build) }
    it { is_expected.to belong_to(:auto_canceled_by).optional }
  end

  describe 'validations' do
    it { is_expected.to validate_presence_of(:job_id) }
    it { is_expected.to validate_presence_of(:partition_id) }
    it { is_expected.to validate_presence_of(:project_id) }
  end

  describe 'enums' do
    it 'has defined enum values' do
      is_expected.to define_enum_for(:cancellation_reason)
        .with_values(user_canceled: 0, auto_canceled: 1, timeout: 2, pipeline_canceled: 3, force_canceled: 4)
    end
  end

  describe 'association scopes' do
    it 'loads the build through the partition scope' do
      intervention = create(:ci_job_intervention, :canceled, build: build, user: user)

      expect(intervention.reload.build).to eq(build)
    end

    it 'loads auto_canceled_by through the partition scope' do
      intervention = create(:ci_job_intervention, :auto_canceled, build: build)

      expect(intervention.reload.auto_canceled_by).to be_a(Ci::Pipeline)
    end

    it 'is reachable from the build and the user', :aggregate_failures do
      intervention = create(:ci_job_intervention, :canceled, build: build, user: user)

      expect(build.reload.intervention).to eq(intervention)
    end
  end

  describe 'partitioning' do
    it 'includes Ci::Partitionable' do
      expect(described_class.included_modules).to include(Ci::Partitionable)
    end

    it 'has correct table name' do
      expect(described_class.table_name).to eq('p_ci_job_interventions')
    end
  end

  describe 'nullable cancellation columns' do
    it 'allows an erase-only row without cancellation data', :aggregate_failures do
      intervention = FactoryBot.build(:ci_job_intervention, :erased, build: build)

      expect(intervention).to be_valid
      expect(intervention.canceled_at).to be_nil
      expect(intervention.cancellation_reason).to be_nil
    end
  end

  describe '.record_cancellation' do
    let(:new_build) { create(:ci_build) }

    def intervention_for(build)
      described_class.find_by!(job_id: build.id, partition_id: build.partition_id)
    end

    it 'records a user cancellation', :aggregate_failures do
      described_class.record_cancellation(build: new_build, user: user)

      intervention = intervention_for(new_build)
      expect(intervention.user_id).to eq(user.id)
      expect(intervention.project_id).to eq(new_build.project_id)
      expect(intervention.canceled_at).to be_present
      expect(intervention).to be_user_canceled
    end

    it 'allows a nil user', :aggregate_failures do
      described_class.record_cancellation(build: new_build, user: nil)

      intervention = intervention_for(new_build)
      expect(intervention.user_id).to be_nil
      expect(intervention).to be_user_canceled
    end

    it 'records force_canceled when force is true' do
      described_class.record_cancellation(build: new_build, user: user, force: true)

      expect(intervention_for(new_build)).to be_force_canceled
    end

    it 'allows a nil user when force canceling an existing cancellation', :aggregate_failures do
      described_class.record_cancellation(build: new_build, user: user)
      described_class.record_cancellation(build: new_build, user: nil, force: true)

      intervention = intervention_for(new_build)
      expect(intervention).to be_force_canceled
      expect(intervention.user_id).to be_nil
    end

    it 'does not change an existing row on a non-force cancel' do
      described_class.record_cancellation(build: new_build, user: user)
      described_class.record_cancellation(build: new_build, user: other_user)

      expect(intervention_for(new_build).user_id).to eq(user.id)
    end

    context 'when the build was auto-canceled' do
      let(:auto_canceled_pipeline) { create(:ci_pipeline) }
      let(:auto_canceled_build) do
        create(:ci_build,
          auto_canceled_by_id: auto_canceled_pipeline.id,
          auto_canceled_by_partition_id: auto_canceled_pipeline.partition_id)
      end

      it 'records auto_canceled and the canceling pipeline', :aggregate_failures do
        described_class.record_cancellation(build: auto_canceled_build, user: nil)

        intervention = intervention_for(auto_canceled_build)
        expect(intervention).to be_auto_canceled
        expect(intervention.auto_canceled_by_id).to eq(auto_canceled_pipeline.id)
        expect(intervention.auto_canceled_by_partition_id).to eq(auto_canceled_pipeline.partition_id)
      end

      it 'records force_canceled when force is true (force takes precedence)' do
        described_class.record_cancellation(build: auto_canceled_build, user: user, force: true)

        expect(intervention_for(auto_canceled_build)).to be_force_canceled
      end
    end

    it 'does not create a second row for the same build' do
      described_class.record_cancellation(build: new_build, user: user)

      expect { described_class.record_cancellation(build: new_build, user: user) }
        .not_to change { described_class.count }
    end

    it 'updates reason and user when force canceling an already canceled build', :aggregate_failures do
      described_class.record_cancellation(build: new_build, user: user)
      described_class.record_cancellation(build: new_build, user: other_user, force: true)

      intervention = intervention_for(new_build)
      expect(described_class.where(job_id: new_build.id).count).to eq(1)
      expect(intervention).to be_force_canceled
      expect(intervention.user_id).to eq(other_user.id)
    end
  end

  describe '.record_erase' do
    let(:new_build) { create(:ci_build, :success) }
    let(:erased_at) { Time.current.change(usec: 0) }

    def intervention_for(build)
      described_class.find_by!(job_id: build.id, partition_id: build.partition_id)
    end

    it 'records an erase for a job that was never canceled', :aggregate_failures do
      described_class.record_erase(build: new_build, user: user, erased_at: erased_at)

      intervention = intervention_for(new_build)
      expect(intervention.erased_by_id).to eq(user.id)
      expect(intervention.erased_at).to eq(erased_at)
      expect(intervention.project_id).to eq(new_build.project_id)
      expect(intervention.canceled_at).to be_nil
      expect(intervention.cancellation_reason).to be_nil
    end

    it 'adds erase data to an existing cancellation without changing it', :aggregate_failures do
      described_class.record_cancellation(build: new_build, user: user)

      described_class.record_erase(build: new_build, user: other_user, erased_at: erased_at)

      intervention = intervention_for(new_build)
      expect(intervention.erased_by_id).to eq(other_user.id)
      expect(intervention.erased_at).to eq(erased_at)
      expect(intervention.user_id).to eq(user.id)
      expect(intervention).to be_user_canceled
    end

    it 'does not create a second row for the same build' do
      described_class.record_erase(build: new_build, user: user, erased_at: erased_at)

      expect { described_class.record_erase(build: new_build, user: user, erased_at: erased_at) }
        .not_to change { described_class.count }
    end

    it 'allows a nil user' do
      described_class.record_erase(build: new_build, user: nil, erased_at: erased_at)

      expect(intervention_for(new_build).erased_by_id).to be_nil
    end
  end

  describe '.determine_reason' do
    it 'returns user_canceled by default' do
      expect(described_class.determine_reason(build, false)).to eq(:user_canceled)
    end

    it 'returns force_canceled when forced' do
      expect(described_class.determine_reason(build, true)).to eq(:force_canceled)
    end

    it 'returns auto_canceled when the build has auto_canceled_by_id' do
      auto_canceled_build = create(:ci_build, auto_canceled_by: create(:ci_pipeline))

      expect(described_class.determine_reason(auto_canceled_build, false)).to eq(:auto_canceled)
    end
  end
end
