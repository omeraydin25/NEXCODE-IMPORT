# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Geo::GeoTasks, feature_category: :geo_replication do
  include ::EE::GeoHelpers

  describe '.set_primary_geo_node' do
    before do
      allow(GeoNode).to receive_messages(
        current_node_name: 'https://primary.geo.example.com',
        current_node_url: 'https://primary.geo.example.com'
      )
    end

    it 'sets the primary node' do
      expect { subject.set_primary_geo_node }.to output(%r{https://primary.geo.example.com/ is now the primary Geo node}).to_stdout
    end

    it 'returns error when there is already a Primary node' do
      create(:geo_node, :primary)

      expect { subject.set_primary_geo_node }.to output(/Error saving Geo node:/).to_stdout
    end
  end

  describe '.set_secondary_as_primary' do
    let!(:primary) { create(:geo_node, :primary) }
    let!(:secondary) { create(:geo_node) }

    before do
      allow(GeoNode).to receive(:current_node).and_return(secondary)
      allow_next_instance_of(Gitlab::Geo::CronManager) do |cron_manager|
        allow(cron_manager).to receive(:enable_all_jobs!).and_return(true)
      end
      allow(Gitlab::SidekiqConfig::CronJobInitializer).to receive(:execute).and_return(true)
      allow(Gitlab::Geo::LogicalReplication).to receive(:in_use?).and_return(false)
    end

    it 'aborts if the primary node is not set' do
      primary.update_column(:primary, false)

      expect(subject).to receive(:abort).with('The primary Geo site is not set').and_raise('aborted')

      expect { subject.set_secondary_as_primary }.to raise_error('aborted')
    end

    context 'without secondary geo node' do
      let(:secondary) { nil }

      it 'aborts if current node is not identified' do
        expect(subject).to receive(:abort).with('Current node is not identified').and_raise('aborted')

        expect { subject.set_secondary_as_primary }.to raise_error('aborted')
      end
    end

    it 'does nothing if run on a node that is not a secondary' do
      primary.update_column(:primary, false)
      secondary.update!(primary: true)

      expect(subject).not_to receive(:abort)

      expect { subject.set_secondary_as_primary }.to output(/#{secondary.url} is already the primary Geo site/).to_stdout
      expect(secondary.reload).to be_primary
      expect(primary.reload).to be_secondary
    end

    it 'still initializes cron jobs and schedules a partition sync when the node is already the primary' do
      primary.update_column(:primary, false)
      secondary.update!(primary: true)

      expect(subject).to receive(:initialize_cron_jobs)
      expect(::Database::PartitionManagementWorker).to receive(:perform_async)

      expect { subject.set_secondary_as_primary }.to output(/is already the primary Geo site/).to_stdout
    end

    it 'sets the secondary as the primary node' do
      expect(subject).not_to receive(:abort)

      expect { subject.set_secondary_as_primary }.to output(/#{secondary.url} is now the primary Geo site/).to_stdout
      expect(secondary.reload).to be_primary
    end

    it 'sets the secondary as the primary node, even if the secondary is disabled' do
      secondary.update_column(:enabled, false)

      expect(subject).not_to receive(:abort)

      expect { subject.set_secondary_as_primary }.to output(/#{secondary.url} is now the primary Geo site/).to_stdout
      expect(secondary.reload).to be_primary
      expect(secondary.reload).to be_enabled
    end

    it 'enables all cron jobs' do
      expect_next_instance_of(Gitlab::Geo::CronManager) do |cron_manager|
        expect(cron_manager).to receive(:enable_all_jobs!).and_return(true)
      end

      subject.set_secondary_as_primary
    end

    it 'executes Gitlab::SidekiqConfig::CronJobInitializer' do
      expect(Gitlab::SidekiqConfig::CronJobInitializer).to receive(:execute).and_return(true)

      subject.set_secondary_as_primary
    end

    it 'does not schedule a partition sync' do
      expect(::Database::PartitionManagementWorker).not_to receive(:perform_async)

      subject.set_secondary_as_primary
    end

    context 'when in logical replication mode' do
      let(:sync_service) { instance_double(Gitlab::Database::SyncSequencesWithTableData) }
      let(:activity_result) do
        instance_double(
          Gitlab::Geo::PublisherWriteActivityCheck::Result, status: :no_writes, message: 'no writes detected', blocking?: false
        )
      end

      before do
        allow(Gitlab::Geo::LogicalReplication).to receive(:in_use?).and_return(true)
        allow(Gitlab::Geo::LogicalReplication).to receive(:ensure_no_active_subscription!)
        allow(Gitlab::Database::SyncSequencesWithTableData).to receive(:new).and_return(sync_service)
        allow(sync_service).to receive(:execute)
        allow(Gitlab::Geo::PublisherWriteActivityCheck).to receive(:execute).and_return(activity_result)
      end

      it 'expires the feature flag cache before deciding the replication mode' do
        expect(Feature).to receive(:expire_cache).with(:geo_postgresql_replication_agnostic).ordered
        expect(Gitlab::Geo::LogicalReplication).to receive(:in_use?).ordered.and_return(true)

        subject.set_secondary_as_primary
      end

      it 'schedules a full partition sync once the site is the primary' do
        expect(Gitlab::SidekiqConfig::CronJobInitializer).to receive(:execute).ordered.and_return(true)
        expect(::Database::PartitionManagementWorker).to receive(:perform_async).ordered

        subject.set_secondary_as_primary
      end

      it 'checks for active subscriptions before and after syncing sequences' do
        expect(Gitlab::Geo::LogicalReplication).to receive(:ensure_no_active_subscription!).ordered
        expect(sync_service).to receive(:execute).ordered
        expect(Gitlab::Geo::LogicalReplication).to receive(:ensure_no_active_subscription!).ordered

        subject.set_secondary_as_primary

        expect(secondary.reload).to be_primary
      end

      it 'checks the subscription first, then publisher write activity before and after the sync' do
        expect(Gitlab::Geo::LogicalReplication).to receive(:ensure_no_active_subscription!).ordered
        expect(Gitlab::Geo::PublisherWriteActivityCheck).to receive(:execute).ordered.and_return(activity_result)
        expect(sync_service).to receive(:execute).ordered
        expect(Gitlab::Geo::PublisherWriteActivityCheck).to receive(:execute).ordered.and_return(activity_result)
        expect(Gitlab::Geo::LogicalReplication).to receive(:ensure_no_active_subscription!).ordered

        subject.set_secondary_as_primary

        expect(secondary.reload).to be_primary
      end

      context 'when the publisher was unreachable on the first check' do
        let(:activity_result) do
          instance_double(
            Gitlab::Geo::PublisherWriteActivityCheck::Result, status: :unreachable, message: 'unreachable', blocking?: false
          )
        end

        it 'promotes without a second attempt to reach it' do
          subject.set_secondary_as_primary

          expect(Gitlab::Geo::PublisherWriteActivityCheck).to have_received(:execute).once
          expect(secondary.reload).to be_primary
        end
      end

      context 'when writes appear only during the sequence sync' do
        let(:blocking_result) do
          instance_double(
            Gitlab::Geo::PublisherWriteActivityCheck::Result, status: :writes_detected, message: 'writes detected', blocking?: true
          )
        end

        before do
          allow(Gitlab::Geo::PublisherWriteActivityCheck).to receive(:execute)
            .and_return(activity_result, blocking_result)
        end

        it 'aborts after the sync and before the flip' do
          expect(sync_service).to receive(:execute)

          expect { subject.set_secondary_as_primary }
            .to raise_error(Gitlab::Geo::PublisherWriteActivityCheck::Error, 'writes detected')

          expect(secondary.reload).not_to be_primary
          expect(primary.reload).to be_primary
        end
      end

      context 'when the write activity check reports blocking' do
        let(:activity_result) do
          instance_double(
            Gitlab::Geo::PublisherWriteActivityCheck::Result, status: :writes_detected, message: 'writes detected', blocking?: true
          )
        end

        it 'aborts the promotion before syncing sequences, printing the message only once' do
          expect(sync_service).not_to receive(:execute)

          expect do
            subject.set_secondary_as_primary
          rescue Gitlab::Geo::PublisherWriteActivityCheck::Error
            nil
          end.not_to output(/writes detected/).to_stdout

          expect(secondary.reload).not_to be_primary
          expect(primary.reload).to be_primary
        end
      end

      context 'when GEO_SKIP_WRITE_ACTIVITY_CHECK is set' do
        before do
          stub_env('GEO_SKIP_WRITE_ACTIVITY_CHECK', '1')
        end

        it 'skips the check and still promotes' do
          expect(Gitlab::Geo::PublisherWriteActivityCheck).not_to receive(:execute)

          subject.set_secondary_as_primary

          expect(secondary.reload).to be_primary
        end
      end

      it 'aborts the promotion when the sequence sync fails' do
        allow(sync_service).to receive(:execute)
          .and_raise(Gitlab::Database::SyncSequencesWithTableData::SyncError, 'sync failed')

        expect { subject.set_secondary_as_primary }
          .to raise_error(Gitlab::Database::SyncSequencesWithTableData::SyncError)

        expect(secondary.reload).not_to be_primary
        expect(primary.reload).to be_primary
      end

      it 'aborts the promotion when a subscription is still active' do
        allow(Gitlab::Geo::LogicalReplication).to receive(:ensure_no_active_subscription!)
          .and_raise(Gitlab::Geo::LogicalReplication::ActiveSubscriptionError, 'still active')

        expect(sync_service).not_to receive(:execute)

        expect { subject.set_secondary_as_primary }
          .to raise_error(Gitlab::Geo::LogicalReplication::ActiveSubscriptionError)

        expect(secondary.reload).not_to be_primary
        expect(primary.reload).to be_primary
      end
    end

    context 'when not in logical replication mode' do
      before do
        allow(Gitlab::Geo::LogicalReplication).to receive(:in_use?).and_return(false)
      end

      it 'does not sync sequences and says so in the output' do
        expect(Gitlab::Database::SyncSequencesWithTableData).not_to receive(:new)

        expect { subject.set_secondary_as_primary }
          .to output(/Streaming replication mode: skipping sequence synchronization/).to_stdout
      end

      it 'does not run the write activity check' do
        expect(Gitlab::Geo::PublisherWriteActivityCheck).not_to receive(:execute)

        subject.set_secondary_as_primary
      end
    end
  end

  describe '.enable_maintenance_mode' do
    context 'when MAINTENANCE_MESSAGE is present' do
      before do
        stub_env('MAINTENANCE_MESSAGE', 'foo')
      end

      it 'enables maintenance mode' do
        described_class.enable_maintenance_mode

        expect(::Gitlab::CurrentSettings.maintenance_mode?).to be_truthy
      end

      it 'sets the maintenance mode message application setting to MAINTENANCE_MESSAGE' do
        described_class.enable_maintenance_mode

        expect(::Gitlab::CurrentSettings.maintenance_mode_message).to eq('foo')
      end

      it 'outputs what it is doing' do
        expect do
          described_class.enable_maintenance_mode
        end.to output("Enabling GitLab Maintenance Mode\n").to_stdout
      end
    end

    context 'when MAINTENANCE_MESSAGE is not present' do
      it 'enables maintenance mode' do
        described_class.enable_maintenance_mode

        expect(::Gitlab::CurrentSettings.maintenance_mode?).to be_truthy
      end

      it 'does not set the maintenance mode message application setting' do
        described_class.enable_maintenance_mode

        expect(::Gitlab::CurrentSettings.maintenance_mode_message).to be_nil
      end

      it 'outputs what it is doing' do
        expect do
          described_class.enable_maintenance_mode
        end.to output("Enabling GitLab Maintenance Mode\n").to_stdout
      end
    end
  end

  describe '.drain_non_geo_queues' do
    before do
      allow(described_class).to receive(:validate_geo_queues_exist!)
    end

    it 'disables all non-Geo Sidekiq cron jobs' do
      cronjob1 = instance_double(Sidekiq::Cron::Job)
      cronjob2 = instance_double(Sidekiq::Cron::Job)
      allow(Sidekiq::Cron::Job).to receive(:all).and_return([cronjob1, cronjob2])
      expect(cronjob1).to receive(:disable!)
      expect(cronjob2).to receive(:disable!)

      described_class.drain_non_geo_queues
    end

    it 'enables Geo primary Sidekiq cron jobs' do
      cronjob1 = instance_double(Sidekiq::Cron::Job)
      cronjob2 = instance_double(Sidekiq::Cron::Job)
      allow(described_class).to receive(:geo_primary_jobs).and_return(%w[foo bar])
      allow(Sidekiq::Cron::Job).to receive(:find).with('foo').and_return(cronjob1)
      allow(Sidekiq::Cron::Job).to receive(:find).with('bar').and_return(cronjob2)
      expect(cronjob1).to receive(:enable!)
      expect(cronjob2).to receive(:enable!)

      described_class.drain_non_geo_queues
    end

    it 'waits until all non-Geo queues are empty' do
      queue1 = instance_double(Sidekiq::Queue, name: 'foo')
      queue2 = instance_double(Sidekiq::Queue, name: 'geo_bar')
      queue3 = instance_double(Sidekiq::Queue, name: 'baz')
      allow(Sidekiq::Queue).to receive(:all).and_return([queue1, queue2, queue3])

      # Simulate the draining of relevant queues. Failure modes include:
      #
      # * Queue#size gets called more than the specified number of times
      # * Queue#size gets called fewer than the specified number of times
      expect(queue1).to receive(:size).and_return(5).once
      expect(queue1).to receive(:size).and_return(0).once
      expect(queue3).to receive(:size).and_return(99).twice
      expect(queue3).to receive(:size).and_return(0).once

      expect(queue2).not_to receive(:size)
      expect(described_class).to receive(:sleep).with(1).twice

      expected_output = <<~MSG
        Sidekiq Queues: Disabling all non-Geo cron jobs
        Sidekiq Queues: Waiting for all non-Geo queues to be empty
        Sidekiq Queues: Non-Geo queues empty
      MSG

      expect do
        described_class.drain_non_geo_queues
      end.to output(expected_output).to_stdout
    end
  end

  describe '.wait_until_replicated_and_verified' do
    it 'delegates the steps' do
      expect(described_class).to receive(:drain_geo_secondary_queues)
      expect(described_class).to receive(:wait_for_database_replication)
      expect(described_class).to receive(:wait_for_geo_log_cursor)
      expect(described_class).to receive(:wait_for_data_replication_and_verification)

      described_class.wait_until_replicated_and_verified
    end
  end

  describe '.drain_geo_secondary_queues' do
    it 'waits until all Geo queues are empty' do
      allow(described_class).to receive(:validate_geo_queues_exist!)
      queue1 = instance_double(Sidekiq::Queue, name: 'geo_foo')
      queue2 = instance_double(Sidekiq::Queue, name: 'bar')
      queue3 = instance_double(Sidekiq::Queue, name: 'geo_baz')
      allow(Sidekiq::Queue).to receive(:all).and_return([queue1, queue2, queue3])

      expect(queue1).to receive(:size).and_return(5).once
      expect(queue1).to receive(:size).and_return(0).once
      expect(queue3).to receive(:size).and_return(99).twice
      expect(queue3).to receive(:size).and_return(0).once

      expect(queue2).not_to receive(:size)
      expect(described_class).to receive(:sleep).with(1).twice

      described_class.drain_geo_secondary_queues
    end

    it 'outputs what it is doing' do
      allow(described_class).to receive(:validate_geo_queues_exist!)
      expected_output = <<~MSG
        Sidekiq Queues: Waiting for all Geo queues to be empty
        Sidekiq Queues: Geo queues empty
      MSG

      expect do
        described_class.drain_geo_secondary_queues
      end.to output(expected_output).to_stdout
    end
  end

  describe '.wait_for_database_replication' do
    let(:health_check) { instance_double(Gitlab::Geo::HealthCheck) }

    before do
      allow(Gitlab::Geo::HealthCheck).to receive(:new).and_return(health_check)
      allow(Gitlab::Geo::LogicalReplication).to receive(:in_use?).and_return(false)
    end

    context 'when in logical replication mode' do
      let(:readiness_check_class) { Tasks::Gitlab::Geo::LogicalReplication::ReadinessCheck }
      let(:readiness_result) do
        readiness_check_class::Result.new(status: :ready, message: 'Subscription geo_subscription is ready to drop')
      end

      before do
        allow(Gitlab::Geo::LogicalReplication).to receive_messages(
          in_use?: true, subscription_names: ['geo_subscription']
        )
        allow(readiness_check_class).to receive(:new)
          .and_return(instance_double(readiness_check_class, execute: readiness_result))
      end

      it 'checks the subscription instead of the streaming lag' do
        expect(Feature).to receive(:expire_cache).with(:geo_postgresql_replication_agnostic).ordered
        expect(Gitlab::Geo::LogicalReplication).to receive(:in_use?).ordered.and_return(true)
        expect(health_check).not_to receive(:db_replication_lag_seconds)

        expect { described_class.wait_for_database_replication }
          .to output(/Subscription geo_subscription is ready to drop/).to_stdout

        expect(readiness_check_class).to have_received(:new)
          .with(hash_including(subscriber: ApplicationRecord.connection.raw_connection))
      end

      context 'when the subscriber is not ready' do
        let(:readiness_result) do
          readiness_check_class::Result.new(status: :lagging, message: 'The subscriber did not catch up')
        end

        it 'aborts with the reason and names the override' do
          expect(described_class).to receive(:abort)
            .with(a_string_including('The subscriber did not catch up', 'GEO_SKIP_REPLICATION_CHECK=1'))
            .and_raise('aborted')

          expect { described_class.wait_for_database_replication }.to raise_error('aborted')
        end
      end

      context 'when GEO_SKIP_REPLICATION_CHECK is set' do
        before do
          stub_env('GEO_SKIP_REPLICATION_CHECK', '1')
        end

        it 'skips the wait' do
          expect { described_class.wait_for_database_replication }
            .to output(/GEO_SKIP_REPLICATION_CHECK=1 set/).to_stdout

          expect(readiness_check_class).not_to have_received(:new)
        end
      end

      context 'when an earlier drop already detached the slot' do
        let(:readiness_result) do
          readiness_check_class::Result.new(status: :slot_detached, message: 'Subscription has no replication slot')
        end

        it 'reports it and carries on' do
          expect(described_class).not_to receive(:abort)

          expect { described_class.wait_for_database_replication }
            .to output(/Subscription has no replication slot/).to_stdout
        end
      end

      context 'when the publisher is unreachable' do
        let(:readiness_result) do
          readiness_check_class::Result.new(status: :unreachable, message: 'Could not connect to the publisher')
        end

        it 'aborts, because nothing was verified' do
          expect(described_class).to receive(:abort)
            .with(a_string_including('Could not connect to the publisher', 'GEO_SKIP_REPLICATION_CHECK=1'))
            .and_raise('aborted')

          expect { described_class.wait_for_database_replication }.to raise_error('aborted')
        end
      end

      context 'when the check raises a database error' do
        before do
          readiness_check = instance_double(readiness_check_class)
          allow(readiness_check).to receive(:execute).and_raise(PG::UndefinedTable, 'relation does not exist')
          allow(readiness_check_class).to receive(:new).and_return(readiness_check)
        end

        it 'aborts with the error and names the override' do
          expect(described_class).to receive(:abort)
            .with(a_string_including('Error checking the replication: relation does not exist',
              'GEO_SKIP_REPLICATION_CHECK=1'))
            .and_raise('aborted')

          expect { described_class.wait_for_database_replication }.to raise_error('aborted')
        end
      end

      context 'when listing the subscriptions fails' do
        before do
          allow(Gitlab::Geo::LogicalReplication).to receive(:subscription_names)
            .and_raise(ActiveRecord::StatementInvalid, 'PG::UndefinedTable')
        end

        it 'aborts with the error and names the override' do
          expect(described_class).to receive(:abort)
            .with(a_string_including('Error checking the replication: PG::UndefinedTable', 'GEO_SKIP_REPLICATION_CHECK=1'))
            .and_raise('aborted')

          expect { described_class.wait_for_database_replication }.to raise_error('aborted')
        end
      end

      context 'when the subscription was already dropped' do
        before do
          allow(Gitlab::Geo::LogicalReplication).to receive(:subscription_names).and_return([])
        end

        it 'skips the wait' do
          expect { described_class.wait_for_database_replication }
            .to output(/No logical replication subscription left/).to_stdout

          expect(readiness_check_class).not_to have_received(:new)
        end
      end
    end

    context 'when db_replication_lag_seconds is nil' do
      before do
        allow(health_check).to receive(:db_replication_lag_seconds).and_return(nil)
      end

      it 'returns immediately without sleeping' do
        expect(described_class).not_to receive(:sleep)
        expected_output = "Database replication: Replication method unknown. Skipping wait for DB replication.\n"
        expect { described_class.wait_for_database_replication }.to output(expected_output).to_stdout
      end
    end

    context 'when db_replication_lag_seconds is not nil' do
      let(:lag) { 1.34 }
      let(:replication_working) { true }
      let(:abort_message) do
        'Database replication: Replication is configured but not working, so this planned failover check ' \
          'cannot verify that the site has caught up. Run `gitlab-rake gitlab:geo:check`, restore replication, ' \
          'and run this task again. For an unplanned failover, skip this task and promote directly. To continue ' \
          'a planned failover past this database check, set GEO_SKIP_REPLICATION_CHECK=1.'
      end

      before do
        allow(health_check).to receive_messages(
          db_replication_lag_seconds: lag, replication_working?: replication_working
        )
      end

      context 'when replication is not working' do
        let(:replication_working) { false }

        it 'aborts without sleeping', :aggregate_failures do
          expect(described_class).not_to receive(:sleep)
          expect(described_class).to receive(:abort).with(abort_message).and_raise('aborted')

          expect { described_class.wait_for_database_replication }.to raise_error('aborted')
        end
      end

      context 'when replication stops working during the wait' do
        before do
          allow(health_check).to receive(:replication_working?).and_return(true, false)
        end

        it 'aborts after sleeping', :aggregate_failures do
          expect(described_class).to receive(:sleep).with(lag).once
          expect(described_class).to receive(:abort).with(abort_message).and_raise('aborted')

          expect { described_class.wait_for_database_replication }.to raise_error('aborted')
        end
      end

      context 'when GEO_SKIP_REPLICATION_CHECK is set' do
        before do
          stub_env('GEO_SKIP_REPLICATION_CHECK', '1')
        end

        context 'when replication is not working' do
          let(:replication_working) { false }

          it 'waits out the lag without checking replication', :aggregate_failures do
            expect(described_class).to receive(:sleep).with(lag).once
            expect(described_class).not_to receive(:abort)
            expect(health_check).not_to receive(:replication_working?)

            expected_output = <<~MSG
              Database replication: GEO_SKIP_REPLICATION_CHECK=1 set. Skipping the replication check.
              Database replication: Waiting for database replication to catch up
              Database replication: Caught up
            MSG

            expect { described_class.wait_for_database_replication }.to output(expected_output).to_stdout
          end
        end

        context 'when replication is working' do
          it 'still waits out the lag' do
            expect(described_class).to receive(:sleep).with(lag).once

            expect { described_class.wait_for_database_replication }
              .to output(/Waiting for database replication to catch up/).to_stdout
          end
        end
      end

      it 'waits until database replication has caught up' do
        expect(described_class).to receive(:sleep).with(lag).once

        expected_output = <<~MSG
          Database replication: Waiting for database replication to catch up
          Database replication: Caught up
        MSG

        expect do
          described_class.wait_for_database_replication
        end.to output(expected_output).to_stdout
      end
    end
  end

  describe '.wait_for_geo_log_cursor' do
    it 'waits until Geo log cursor has caught up' do
      status = instance_double(GeoNodeStatus)
      allow(GeoNodeStatus).to receive(:new).and_return(status)
      latest_event = instance_double(::Geo::EventLog)
      allow(::Geo::EventLog).to receive(:latest_event).and_return(latest_event)

      expect(latest_event).to receive(:id).and_return(123).exactly(3).times
      expect(status).to receive(:current_cursor_last_event_id).and_return(98)
      expect(status).to receive(:current_cursor_last_event_id).and_return(115)
      expect(status).to receive(:current_cursor_last_event_id).and_return(123)
      expect(described_class).to receive(:sleep).with(1).twice

      expected_output = <<~MSG
        Geo log cursor: Wait Geo log cursor to have processed all events on this secondary
        Geo log cursor: Latest known ID: 123, current cursor ID: 98
        Geo log cursor: Latest known ID: 123, current cursor ID: 115
        Geo log cursor: Latest known ID: 123, current cursor ID: 123
        Geo log cursor: Caught up
      MSG

      expect do
        described_class.wait_for_geo_log_cursor
      end.to output(expected_output).to_stdout
    end
  end

  describe '.wait_for_data_replication_and_verification' do
    it 'waits until all data is replicated and verified' do
      status_check = instance_double(Gitlab::Geo::GeoNodeStatusCheck)
      expect(described_class).to receive(:do_status_check).and_return(status_check).exactly(3).times

      expect(status_check).to receive(:replication_verification_complete?).and_return(false).twice
      expect(status_check).to receive(:replication_verification_complete?).and_return(true)
      expect(status_check).to receive(:print_replication_verification_status).twice

      # The print status method is stubbed, so its output is not shown here
      expected_output = <<~MSG
        Data replication/verification: Wait for all data to be replicated and verified
        Data replication/verification: All data successfully replicated and verified
      MSG

      expect do
        described_class.wait_for_data_replication_and_verification
      end.to output(expected_output).to_stdout
    end
  end

  describe '.abort_if_tracking_database_not_migrated!' do
    let(:health_check) { instance_double(::Gitlab::Geo::HealthCheck) }

    before do
      allow(::Gitlab::Geo::HealthCheck).to receive(:new).and_return(health_check)
    end

    context 'on a primary site' do
      it 'does not check the tracking database' do
        allow(::Gitlab::Geo).to receive(:secondary_or_org_migration_target?).and_return(false)

        expect(health_check).not_to receive(:tracking_database_needs_migration?)

        expect { described_class.abort_if_tracking_database_not_migrated! }.not_to raise_error
      end
    end

    context 'on a site that can run the status task' do
      before do
        allow(::Gitlab::Geo).to receive(:secondary_or_org_migration_target?).and_return(true)
      end

      it 'does nothing when the tracking database is migrated' do
        allow(health_check).to receive(:tracking_database_needs_migration?).and_return(false)

        expect { described_class.abort_if_tracking_database_not_migrated! }.not_to raise_error
      end

      it 'aborts with the migration commands when migrations are pending' do
        allow(health_check).to receive(:tracking_database_needs_migration?).and_return(true)

        expect { described_class.abort_if_tracking_database_not_migrated! }
          .to abort_execution.with_message(
            %r{pending migrations.*db:migrate:status:geo.*db:migrate:geo}m
          )
      end
    end
  end

  # freeze: true catches accidental mutation causing state leakage across tests.
  # See https://gitlab.com/gitlab-org/gitlab/-/issues/590041
  describe '.do_status_check' do
    let_it_be(:secondary, freeze: true) { create(:geo_node) }

    before do
      stub_current_geo_node(secondary)
    end

    it 'does not aggregate data itself, instead it relies on Geo::MetricsUpdateWorker' do
      expect(GeoNodeStatus).to receive(:fast_current_node_status)
      expect(GeoNodeStatus).not_to receive(:current_node_status)

      described_class.do_status_check
    end

    context 'when a status is cached' do
      it 'returns a Gitlab::Geo::GeoNodeStatusCheck' do
        status = build(:geo_node_status, geo_node: secondary)
        allow(Rails.cache).to receive(:read).with(status.class.cache_key).and_return(status.attributes)

        expect(described_class.do_status_check).to be_a(Gitlab::Geo::GeoNodeStatusCheck)
      end
    end

    context 'when a status is not cached' do
      it 'returns nil' do
        expect(described_class.do_status_check).to be_nil
      end
    end
  end

  describe '.validate_geo_queues_exist!' do
    let(:geo_queue) { instance_double(Sidekiq::Queue, name: 'geo:sync') }
    let(:non_geo_queue) { instance_double(Sidekiq::Queue, name: 'default') }

    before do
      allow(Gitlab::Redis::Queues).to receive(:instances)
                                        .and_return({ main: Gitlab::Redis::Queues })
      allow(Gitlab::Redis::Queues).to receive(:sidekiq_redis)
      allow(Sidekiq::Client).to receive(:via).and_yield
    end

    context 'when Geo queues exist' do
      before do
        allow(Sidekiq::Queue).to receive(:all).and_return([geo_queue, non_geo_queue])
      end

      it 'does not raise an error' do
        expect { described_class.validate_geo_queues_exist! }.not_to raise_error
      end
    end

    context 'when no Geo queues exist' do
      before do
        allow(Sidekiq::Queue).to receive(:all).and_return([non_geo_queue])
      end

      it 'raises an error' do
        expect { described_class.validate_geo_queues_exist! }.to raise_error(
          RuntimeError, "No Geo queues detected. Unable to check if Geo or non-Geo jobs are drained")
      end
    end

    context 'when multiple Redis instances are present' do
      before do
        allow(Gitlab::Redis::Queues).to receive(:instances)
          .and_return({ foo: Gitlab::Redis::Queues, bar: Gitlab::Redis::Queues })
        allow(Gitlab::Redis::Queues).to receive(:sidekiq_redis)
      end

      it 'checks all instances and stops when a Geo queue is found' do
        expect(Sidekiq::Client).to receive(:via).ordered.and_yield
        expect(Sidekiq::Queue).to receive(:all).and_return([non_geo_queue])

        expect(Sidekiq::Client).to receive(:via).ordered.and_yield
        expect(Sidekiq::Queue).to receive(:all).and_return([geo_queue])

        expect { described_class.validate_geo_queues_exist! }.not_to raise_error
      end
    end

    context 'when no Redis instances are present' do
      before do
        allow(Gitlab::Redis::Queues).to receive(:instances).and_return({})
      end

      it 'raises an error' do
        expect { described_class.validate_geo_queues_exist! }.to raise_error(
          RuntimeError, "No Geo queues detected. Unable to check if Geo or non-Geo jobs are drained")
      end
    end
  end
end
