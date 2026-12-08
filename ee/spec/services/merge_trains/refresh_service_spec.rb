# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeTrains::RefreshService, feature_category: :merge_trains do
  include ExclusiveLeaseHelpers

  let_it_be(:maintainer_1) { create(:user) }
  let_it_be(:maintainer_2) { create(:user) }

  let(:service) { described_class.new(merge_request.target_project_id, merge_request.target_branch) }

  describe '#execute', :clean_gitlab_redis_queues do
    subject { service.execute }

    let_it_be_with_reload(:project) { create(:project, maintainers: [maintainer_1, maintainer_2]) }

    let_it_be_with_reload(:merge_request_1) do
      create(:merge_request, :on_train,
        train_creator: maintainer_1,
        source_branch: 'feature', source_project: project,
        target_branch: 'master', target_project: project)
    end

    let_it_be_with_reload(:merge_request_2) do
      create(:merge_request, :on_train,
        train_creator: maintainer_2,
        source_branch: 'signed-commits', source_project: project,
        target_branch: 'master', target_project: project)
    end

    let(:refresh_service_1) { double }
    let(:refresh_service_2) { double }
    let(:refresh_service_1_result) { { status: :success } }
    let(:refresh_service_2_result) { { status: :success } }
    let(:timings) { MergeTrains::RefreshTimings.new }

    before do
      allow(MergeTrains::RefreshTimings).to receive(:new).and_return(timings)
      allow(MergeTrains::RefreshMergeRequestService)
        .to receive(:new).with(project, maintainer_1, anything) { refresh_service_1 }
      allow(MergeTrains::RefreshMergeRequestService)
        .to receive(:new).with(project, maintainer_2, anything) { refresh_service_2 }

      allow(refresh_service_1).to receive(:execute) { refresh_service_1_result }
      allow(refresh_service_2).to receive(:execute) { refresh_service_2_result }
    end

    context 'when merge request 1 is passed' do
      let(:merge_request) { merge_request_1 }

      it 'executes RefreshMergeRequestService to all the following merge requests' do
        expect(refresh_service_1).to receive(:execute).with(merge_request_1)
        expect(refresh_service_2).to receive(:execute).with(merge_request_2)

        subject
      end

      context 'when refresh service 1 returns error status' do
        let(:refresh_service_1_result) { { status: :error, message: 'Failed to create ref' } }

        it 'specifies require_recreate to refresh service 2' do
          expect(MergeTrains::RefreshMergeRequestService)
            .to receive(:new)
            .with(project, maintainer_2, require_recreate: true, timings: timings) { refresh_service_2 }

          subject
        end
      end

      context 'when refresh service 1 returns success status and did not create a pipeline' do
        let(:refresh_service_1_result) { { status: :success, pipeline_created: false } }

        it 'does not specify require_recreate to refresh service 2' do
          expect(MergeTrains::RefreshMergeRequestService)
            .to receive(:new)
            .with(project, maintainer_2, require_recreate: false, timings: timings) { refresh_service_2 }

          subject
        end
      end

      context 'when refresh service 1 returns success status and created a pipeline' do
        let(:refresh_service_1_result) { { status: :success, pipeline_created: true } }

        it 'specifies require_recreate to refresh service 2' do
          expect(MergeTrains::RefreshMergeRequestService)
            .to receive(:new)
            .with(project, maintainer_2, require_recreate: true, timings: timings) { refresh_service_2 }

          subject
        end
      end

      context 'when merge request 1 is not on a merge train' do
        let(:merge_request) { merge_request_1 }
        let!(:merge_request_1) { create(:merge_request) }

        it 'does not refresh' do
          expect(refresh_service_1).not_to receive(:execute).with(merge_request_1)

          subject
        end
      end

      context 'when merge request 1 was on a merge train' do
        before do
          allow(merge_request_1.merge_train_car).to receive(:cleanup_ref)
          merge_request_1.merge_train_car.update_column(
            :status,
            MergeTrains::Car.state_machines[:status].states[:merged].value
          )
        end

        it 'does not refresh' do
          expect(refresh_service_1).not_to receive(:execute).with(merge_request_1)

          subject
        end
      end
    end

    context 'when merge request 2 is passed' do
      let(:merge_request) { merge_request_2 }

      it 'executes RefreshMergeRequestService to all the merge requests from beginning' do
        expect(refresh_service_1).to receive(:execute).with(merge_request_1)
        expect(refresh_service_2).to receive(:execute).with(merge_request_2)

        subject
      end
    end

    context 'when the exclusive lease is already taken' do
      let(:merge_request) { merge_request_1 }

      before do
        stub_exclusive_lease_taken(service.send(:lease_key), timeout: described_class::LEASE_TIMEOUT)
      end

      it 'does not execute any refresh' do
        expect(refresh_service_1).not_to receive(:execute)
        expect(refresh_service_2).not_to receive(:execute)

        expect(subject).to be_error
        expect(subject.reason).to eq(:lease_taken)
        expect(subject.payload).to eq(lease_taken: true)
      end
    end

    context 'when cars are removed, merged, or get a pipeline' do
      let(:merge_request) { merge_request_1 }
      let(:clock) { [100.0] }

      let(:refresh_service_1_result) do
        spend(:merge, 1.25)
        { status: :error, removal_reason: :merge_failed }
      end

      let(:refresh_service_2_result) do
        spend(:validation, 0.125)
        spend(:train_ref, 0.25)
        spend(:pipeline_creation, 0.5)
        { status: :success, pipeline_created: true }
      end

      before do
        allow(::Gitlab::Metrics::System).to receive(:monotonic_time) { clock.first }
      end

      def spend(phase, seconds)
        timings.instrument(phase) { clock[0] += seconds }
      end

      it 'summarizes the pass' do
        expect(subject.payload).to eq(
          cars_processed: 2,
          deferred: false,
          pipelines_created: 1,
          merges: 0,
          removal_reasons: ['merge_failed'],
          validation_duration_s: 0.125,
          train_ref_duration_s: 0.25,
          pipeline_creation_duration_s: 0.5,
          merge_duration_s: 1.25,
          deferred_cars: 0,
          lease_lost: false
        )
      end

      context 'when a car merges' do
        before do
          allow(refresh_service_2).to receive(:execute) do |merge_request|
            allow(merge_request).to receive(:merged?).and_return(true)
            allow(merge_request.merge_train_car).to receive(:merged?).and_return(true)

            timings.observe_merge_wait(4.0)
            spend(:merge, 2.0)
            { status: :success }
          end
        end

        it 'counts the merge and adds up the merge durations' do
          expect(subject.payload).to include(merges: 1, merge_duration_s: 3.25, max_merge_wait_duration_s: 4.0)
        end
      end

      context 'when a merge request was merged outside the train' do
        before do
          allow(refresh_service_2).to receive(:execute) do |merge_request|
            allow(merge_request).to receive(:merged?).and_return(true)

            { status: :error, removal_reason: :not_open }
          end
        end

        it 'does not count a merge' do
          expect(subject.payload).to include(merges: 0, removal_reasons: %w[merge_failed not_open])
        end
      end

      context 'when the refresh destroys the car' do
        before do
          allow(refresh_service_2).to receive(:execute) do |merge_request|
            merge_request.merge_train_car.destroy!
            merge_request.reload

            { status: :error, removal_reason: :not_open }
          end
        end

        it 'does not count a merge' do
          expect(subject.payload).to include(merges: 0, removal_reasons: %w[merge_failed not_open])
        end
      end

      context 'when a stuck car is removed without an error' do
        let(:refresh_service_2_result) { { status: :success, pipeline_created: false, removal_reason: :closed } }

        it 'records its removal reason' do
          expect(subject.payload).to include(removal_reasons: %w[merge_failed closed])
        end
      end
    end

    context 'when the lease cannot be renewed' do
      let(:merge_request) { merge_request_1 }

      it 'stops processing cars' do
        expect(service).to receive(:renew_lease!).and_return(false)

        expect(refresh_service_1).not_to receive(:execute)
        expect(refresh_service_2).not_to receive(:execute)

        subject
      end
    end

    context 'when the lease is lost after the first car' do
      let(:merge_request) { merge_request_1 }

      it 'reports the lost lease with the partial totals' do
        allow(service).to receive(:renew_lease!).and_return(true, false)

        expect(subject.payload).to include(cars_processed: 1, deferred_cars: 0, lease_lost: true)
      end
    end

    context 'when the lease is renewed successfully' do
      let(:merge_request) { merge_request_1 }

      it 'processes all cars' do
        allow(service).to receive(:renew_lease!).and_return(true)

        expect(refresh_service_1).to receive(:execute).with(merge_request_1)
        expect(refresh_service_2).to receive(:execute).with(merge_request_2)

        subject
      end
    end

    context 'when the time budget runs out before the last car' do
      let(:merge_request) { merge_request_1 }

      before do
        stub_const("#{described_class}::TIME_BUDGET", 0)
      end

      it 'does not stop while no car has needed any work' do
        expect(refresh_service_1).to receive(:execute).with(merge_request_1)
        expect(refresh_service_2).to receive(:execute).with(merge_request_2)
        expect(MergeTrains::RefreshWorker).not_to receive(:perform_async)

        expect(subject.payload).to include(cars_processed: 2, deferred: false, deferred_cars: 0)
      end

      context 'when the first car merges' do
        before do
          allow(refresh_service_1).to receive(:execute) do |merge_request|
            allow(merge_request).to receive(:merged?).and_return(true)

            refresh_service_1_result
          end
        end

        it 'leaves the rest to another refresh' do
          expect(refresh_service_2).not_to receive(:execute)
          expect(MergeTrains::RefreshWorker).to receive(:perform_async).with(project.id, 'master')

          expect(subject.payload).to include(cars_processed: 1, deferred: true, deferred_cars: 1)
        end
      end

      context 'when the first car creates a pipeline' do
        let(:refresh_service_1_result) { { status: :success, pipeline_created: true } }

        before do
          merge_request_2.merge_train_car.update!(
            status: MergeTrains::Car.state_machines[:status].states[:fresh].value,
            pipeline: create(:ci_pipeline, project: project)
          )
        end

        it 'leaves the rest to another refresh' do
          expect(refresh_service_2).not_to receive(:execute)
          expect(MergeTrains::RefreshWorker).to receive(:perform_async).with(project.id, 'master').at_least(:once)

          subject
        end

        it 'marks the next car stale so the next refresh recreates its pipeline' do
          expect { subject }
            .to change { merge_request_2.merge_train_car.reload.status_name }.from(:fresh).to(:stale)
        end
      end

      context 'when the first car creates a pipeline and the next car is idle' do
        let(:refresh_service_1_result) { { status: :success, pipeline_created: true } }

        it 'enqueues another refresh even though the next car has no pipeline to outdate' do
          expect(refresh_service_2).not_to receive(:execute)
          expect(MergeTrains::RefreshWorker).to receive(:perform_async).with(project.id, 'master').once

          subject
        end
      end
    end

    context 'with configurable concurrency limit' do
      let(:merge_request) { merge_request_1 }

      context 'when plan limit is set' do
        before do
          project.actual_limits.update!(max_pipelines_per_merge_train: 5)
        end

        it 'uses the plan limit for concurrency' do
          train = instance_double(MergeTrains::Train)
          allow(MergeTrains::Train).to receive(:new).and_return(train)
          expect(train).to receive(:refreshable_cars).with(limit: 5).and_return([])

          subject
        end
      end

      context 'when project limit is set and lower than plan limit' do
        before do
          project.actual_limits.update!(max_pipelines_per_merge_train: 20)
          project.ci_cd_settings.update!(max_pipelines_per_merge_train: 3)
        end

        it 'uses the project limit as it is lower' do
          train = instance_double(MergeTrains::Train)
          allow(MergeTrains::Train).to receive(:new).and_return(train)
          expect(train).to receive(:refreshable_cars).with(limit: 3).and_return([])

          subject
        end
      end

      context 'when project limit is set but higher than plan limit' do
        before do
          project.actual_limits.update!(max_pipelines_per_merge_train: 10)
          project.ci_cd_settings.update!(max_pipelines_per_merge_train: 15)
        end

        it 'uses the plan limit as it is lower' do
          train = instance_double(MergeTrains::Train)
          allow(MergeTrains::Train).to receive(:new).and_return(train)
          expect(train).to receive(:refreshable_cars).with(limit: 10).and_return([])

          subject
        end
      end

      context 'when project limit is not set' do
        before do
          project.actual_limits.update!(max_pipelines_per_merge_train: 8)
          project.ci_cd_settings.update!(max_pipelines_per_merge_train: nil)
        end

        it 'uses the plan limit' do
          train = instance_double(MergeTrains::Train)
          allow(MergeTrains::Train).to receive(:new).and_return(train)
          expect(train).to receive(:refreshable_cars).with(limit: 8).and_return([])

          subject
        end
      end

      context 'when no custom limits are set' do
        it 'uses the default concurrency of 20' do
          train = instance_double(MergeTrains::Train)
          allow(MergeTrains::Train).to receive(:new).and_return(train)
          expect(train).to receive(:refreshable_cars).with(limit: 20).and_return([])

          subject
        end
      end

      context 'when project is not found' do
        let(:service) { described_class.new(non_existing_record_id, 'main') }

        it 'falls back to default concurrency' do
          train = instance_double(MergeTrains::Train)
          allow(MergeTrains::Train).to receive(:new).and_return(train)
          expect(train).to receive(:refreshable_cars).with(limit: 20).and_return([])

          service.execute
        end
      end

      context 'when using refreshable_cars' do
        let(:merge_request) { merge_request_1 }

        it 'iterates over refreshable cars' do
          expect(MergeTrains::RefreshMergeRequestService)
            .to receive(:new).with(project, maintainer_1, require_recreate: false, timings: timings).and_call_original
          expect(MergeTrains::RefreshMergeRequestService)
            .to receive(:new)
            .with(project, maintainer_2, require_recreate: anything, timings: timings).and_call_original

          subject
        end
      end
    end
  end

  describe '#execute with batched car lookups', :clean_gitlab_redis_shared_state do
    let_it_be_with_reload(:project) { create(:project, :repository) }

    let(:service) { described_class.new(project.id, 'master') }
    let(:fresh) { MergeTrains::Car.state_machines[:status].states[:fresh].value }

    before_all do
      project.ci_cd_settings.update!(merge_trains_enabled: true, merge_pipelines_enabled: true)
    end

    before do
      stub_licensed_features(merge_trains: true, merge_pipelines: true)
    end

    it 'adds only the predecessor lookup for each extra car on the train', :aggregate_failures do
      add_waiting_cars(%w[feature fix])
      control = ActiveRecord::QueryRecorder.new(skip_cached: false) { service.execute }

      add_waiting_cars(%w[signed-commits csv])

      # Two more cars, each of which still looks up its own predecessor car and
      # that car's merge request. Everything else is loaded in batch up front.
      expect { service.execute }.not_to exceed_all_query_limit(control).with_threshold(4)
      expect(MergeTrains::Car.active.count).to eq(4)
    end

    it 'does not treat a car removed during the refresh as a predecessor', :aggregate_failures do
      add_waiting_cars(%w[feature fix])
      first, second = MergeTrains::Car.by_id.to_a

      # A car that fails validation is destroyed inside the loop, so later cars
      # must not resolve it as their predecessor.
      observed = {}
      allow(MergeTrains::RefreshMergeRequestService).to receive(:new) do
        instance_double(MergeTrains::RefreshMergeRequestService).tap do |service_double|
          allow(service_double).to receive(:execute) do |merge_request|
            car = merge_request.merge_train_car
            observed[car.id] = car.prev_active
            car.destroy! if car.id == first.id

            { status: :success }
          end
        end
      end

      service.execute

      expect(observed.keys).to contain_exactly(first.id, second.id)
      expect(observed[second.id]).to be_nil
    end

    def add_car(source_branch, status: :idle)
      create(:merge_request, :on_train,
        train_creator: maintainer_1,
        status: MergeTrains::Car.state_machines[:status].states[status].value,
        source_branch: source_branch, source_project: project,
        target_branch: 'master', target_project: project)
    end

    # A car waiting on a running pipeline is refreshed without creating a
    # pipeline or merging, which leaves only the per-car lookups behind.
    def add_waiting_cars(source_branches)
      source_branches.each do |source_branch|
        merge_request = add_car(source_branch)

        merge_request.merge_train_car.update!(
          status: fresh, pipeline: create(:ci_pipeline, :running, project: project)
        )

        project.repository.create_ref(project.repository.commit('master').sha, merge_request.train_ref_path)
      end
    end
  end
end
