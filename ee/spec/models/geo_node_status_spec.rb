# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GeoNodeStatus, :geo, feature_category: :geo_replication do
  include ::EE::GeoHelpers

  using RSpec::Parameterized::TableSyntax

  # freeze: true prevents accidental mutation of shared records across examples,
  # catching state leakage that causes flaky tests. See https://gitlab.com/gitlab-org/gitlab/-/issues/590041
  let_it_be(:primary, freeze: true) { create(:geo_node, :primary) }
  let_it_be(:secondary, freeze: true) { create(:geo_node, :secondary) }
  let_it_be(:group, freeze: true)     { create(:group) }
  let_it_be_with_reload(:project_1) { create(:project, group: group) }
  let_it_be_with_reload(:project_2) { create(:project, group: group) }
  let_it_be(:project_3, freeze: true) { create(:project) }
  let_it_be(:project_4, freeze: true) { create(:project) }

  subject(:status) { described_class.current_node_status }

  before do
    # We disable the transaction_open? check because Gitlab::Database::BatchCounter.batch_count
    # is not allowed within a transaction but all RSpec tests run inside of a transaction.
    stub_batch_counter_transaction_open_check
    stub_current_geo_node(secondary)

    # The Geo health check runs needs_migration? for every database, which slows every status load.
    # Gitlab::Geo::HealthCheck has its own spec.
    allow(HealthCheck::Utils).to receive(:process_checks).and_return('')

    primary.reload_status
    secondary.reload_status
  end

  describe '#fast_current_node_status' do
    it 'reads the cache and spawns the worker' do
      expect(described_class).to receive(:spawn_worker).once

      rails_cache = double
      expect(rails_cache).to receive(:read).with(described_class.cache_key)
      expect(Rails).to receive(:cache).and_return(rails_cache)

      described_class.fast_current_node_status
    end
  end

  describe '#update_cache!' do
    it 'writes a cache' do
      status = described_class.new

      rails_cache = double
      allow(Rails).to receive(:cache).and_return(rails_cache)

      expect(rails_cache).to receive(:write).with(described_class.cache_key, kind_of(Hash))

      status.update_cache!
    end
  end

  describe '#for_active_secondaries' do
    it 'excludes primaries and disabled nodes' do
      create(:geo_node_status, geo_node: primary)
      create(:geo_node_status, geo_node: create(:geo_node, :secondary, enabled: false))
      enabled_secondary_status = create(:geo_node_status, geo_node: create(:geo_node, :secondary, enabled: true))

      expect(described_class.for_active_secondaries).to match_array([enabled_secondary_status])
    end
  end

  describe '#healthy?' do
    context 'when health is blank' do
      it 'returns true' do
        status.status_message = ''

        expect(status.healthy?).to be true
      end
    end

    context 'when health is present' do
      it 'returns true' do
        status.status_message = GeoNodeStatus::HEALTHY_STATUS

        expect(status.healthy?).to be true
      end

      it 'returns false' do
        status.status_message = 'something went wrong'

        expect(status.healthy?).to be false
      end
    end

    context 'with outdated? taken into consideration' do
      it 'return false' do
        status.status_message = GeoNodeStatus::HEALTHY_STATUS
        status.updated_at = 61.minutes.ago

        expect(status.healthy?).to be false
      end

      it 'return false' do
        status.status_message = 'something went wrong'
        status.updated_at = 1.minute.ago

        expect(status.healthy?).to be false
      end
    end
  end

  describe '#outdated?' do
    it 'return true' do
      status.updated_at = 61.minutes.ago

      expect(status.outdated?).to be true
    end

    it 'return false' do
      status.updated_at = 1.minute.ago

      expect(status.outdated?).to be false
    end
  end

  describe '#status_message' do
    it 'delegates to the HealthCheck' do
      expect(HealthCheck::Utils).to receive(:process_checks).with(['geo']).once

      status
    end
  end

  describe '#health' do
    stale_status_message = format(
      'Geo node status has not been updated in over %{minutes} minutes. Site status may be stale.',
      minutes: GeoNodeStatus::EXPIRATION_IN_MINUTES
    )

    where(:status_message, :outdated, :expected_health_message) do
      'something went wrong' | true  | 'something went wrong'
      'something went wrong' | false | 'something went wrong'
      ''                     | true  | stale_status_message
      ''                     | false | nil
    end

    with_them do
      it 'returns the expected health message' do
        status.status_message = status_message
        status.updated_at = outdated ? 61.minutes.ago : 1.minute.ago

        expect(status.health).to eq(expected_health_message)
      end
    end
  end

  describe '#db_replication_lag_seconds' do
    context 'when in a secondary node' do
      before do
        allow(Gitlab::Geo).to receive(:secondary?).and_return(true)
        allow(Gitlab::Geo::HealthCheck).to receive(:new).and_return(geo_health_check)
      end

      context 'when replication is enabled' do
        let(:geo_health_check) do
          instance_double(Gitlab::Geo::HealthCheck, perform_checks: '', db_replication_lag_seconds: 1000)
        end

        it 'returns the set replication lag' do
          expect(status.db_replication_lag_seconds).to eq(1000)
        end
      end

      context 'when replication is disabled' do
        let(:geo_health_check) do
          instance_double(Gitlab::Geo::HealthCheck, perform_checks: '', db_replication_lag_seconds: nil)
        end

        before do
          allow(Gitlab::Geo::HealthCheck).to receive(:new).and_return(geo_health_check)
        end

        it 'returns nil' do
          expect(status.db_replication_lag_seconds).to be_nil
        end
      end
    end

    it "doesn't attempt to set replication lag if primary" do
      stub_current_geo_node(primary)

      expect(status.db_replication_lag_seconds).to be_nil
    end
  end

  describe '#replication_slots_used_count' do
    it 'returns the right number of used replication slots' do
      stub_current_geo_node(primary)
      allow(primary).to receive(:replication_slots_used_count).and_return(1)

      expect(status.replication_slots_used_count).to eq(1)
    end
  end

  describe '#replication_slots_used_in_percentage' do
    it 'returns 0 when no replication slots are available' do
      expect(status.replication_slots_used_in_percentage).to eq(0)
    end

    it 'returns 0 when replication slot count is unknown' do
      status.replication_slots_count = nil

      expect(status.replication_slots_used_in_percentage).to eq(0)
    end

    it 'returns the right percentage' do
      stub_current_geo_node(primary)
      status.replication_slots_count = 2
      status.replication_slots_used_count = 1

      expect(status.replication_slots_used_in_percentage).to be_within(0.0001).of(50)
    end
  end

  describe '#replication_slots_max_retained_wal_bytes' do
    it 'returns the number of bytes replication slots are using' do
      stub_current_geo_node(primary)
      allow(primary).to receive(:replication_slots_max_retained_wal_bytes).and_return(2.megabytes)

      expect(status.replication_slots_max_retained_wal_bytes).to eq(2.megabytes)
    end

    it 'handles large values' do
      stub_current_geo_node(primary)
      allow(primary).to receive(:replication_slots_max_retained_wal_bytes).and_return(900.gigabytes)

      expect(status.replication_slots_max_retained_wal_bytes).to eq(900.gigabytes)
    end
  end

  describe 'logical replication slots fields' do
    let(:fields) { described_class::PUBLISHER_STATUS_FIELDS }
    let(:summary) do
      {
        count: 5,
        inactive_count: 2,
        lost_count: 1,
        unreserved_count: 3,
        max_retained_wal_bytes: 2.megabytes
      }
    end

    context 'on the primary' do
      before do
        stub_current_geo_node(primary)
      end

      it 'loads the fields from the logical slots summary' do
        allow(primary).to receive(:logical_replication_slots_summary).and_return(summary)

        expect(status).to have_attributes(
          logical_replication_slots_count: 5,
          logical_replication_slots_inactive_count: 2,
          logical_replication_slots_lost_count: 1,
          logical_replication_slots_unreserved_count: 3,
          logical_replication_slots_max_retained_wal_bytes: 2.megabytes
        )
      end

      it 'clears values from an earlier run when there is no summary' do
        create(:geo_node_status, geo_node: primary, logical_replication_slots_lost_count: 1)
        primary.reload_status
        allow(primary).to receive(:logical_replication_slots_summary).and_return(nil)

        expect(fields.map { |field| status[field] }).to all(be_nil)
      end
    end

    context 'on a secondary' do
      it 'leaves the fields nil' do
        expect(fields.map { |field| status[field] }).to all(be_nil)
      end
    end

    it 'converts string values to integers' do
      status = described_class.new(logical_replication_slots_max_retained_wal_bytes: '1024')

      expect(status.logical_replication_slots_max_retained_wal_bytes).to eq(1024)
    end
  end

  describe '#last_event_id and #last_event_date' do
    it 'returns nil when no events are available' do
      expect(status.last_event_id).to be_nil
      expect(status.last_event_date).to be_nil
    end

    it 'returns the latest event' do
      created_at = Time.zone.today
      event = create(:geo_event_log, created_at: created_at)

      expect(status.last_event_id).to eq(event.id)
      expect(status.last_event_date).to eq(created_at)
    end
  end

  describe '#cursor_last_event_id and #cursor_last_event_date' do
    it 'returns nil when no events are available' do
      expect(status.cursor_last_event_id).to be_nil
      expect(status.cursor_last_event_date).to be_nil
    end

    it 'returns the latest event ID if secondary' do
      allow(Gitlab::Geo).to receive(:secondary?).and_return(true)
      event = create(:geo_event_log_state)

      expect(status.cursor_last_event_id).to eq(event.event_id)
    end

    it 'returns the latest event ID if org_migration_target' do
      stub_feature_flags(org_migration_target_cell: true)
      allow(Gitlab::Geo).to receive(:secondary?).and_return(false)
      event = create(:geo_event_log_state)

      expect(status.cursor_last_event_id).to eq(event.event_id)
    end

    it "doesn't attempt to retrieve cursor if primary" do
      stub_current_geo_node(primary)
      create(:geo_event_log_state)

      expect(status.cursor_last_event_date).to be_nil
      expect(status.cursor_last_event_id).to be_nil
    end
  end

  describe '#current_cursor_last_event_id' do
    context 'when on a primary node' do
      before do
        stub_current_geo_node(primary)
      end

      it 'returns nil' do
        expect(status.current_cursor_last_event_id).to be_nil
      end
    end

    context 'when on a secondary node' do
      it 'returns the minimum of gap_id and last_processed_id' do
        create(:geo_event_log_state, event_id: 10)
        allow(::Gitlab::Geo::EventGapTracking).to receive(:min_gap_id).and_return(15)

        expect(status.current_cursor_last_event_id).to eq(10)
      end
    end

    context 'when on an org migration target node' do
      before do
        stub_feature_flags(org_migration_target_cell: true)
        stub_current_geo_node(secondary)
      end

      it 'returns the minimum of gap_id and last_processed_id' do
        create(:geo_event_log_state, event_id: 20)
        allow(::Gitlab::Geo::EventGapTracking).to receive(:min_gap_id).and_return(25)

        expect(status.current_cursor_last_event_id).to eq(20)
      end
    end
  end

  describe '#load_secondary_or_org_migration_target_data' do
    subject(:status) { described_class.new }

    context 'when on a Geo primary node' do
      before do
        stub_feature_flags(org_migration_target_cell: false)
        stub_current_geo_node(primary)
      end

      it 'does not load org migration target data' do
        status.send(:load_secondary_or_org_migration_target_data)

        expect(status.cursor_last_event_id).to be_nil
      end
    end

    context 'when on a Geo secondary node' do
      before do
        stub_feature_flags(org_migration_target_cell: false)
        stub_current_geo_node(secondary)
        allow(status).to receive(:load_secondary_ssf_replicable_data)
        allow(status).to receive(:load_secondary_usage_data)
        allow(status).to receive(:current_cursor_last_event_id).and_return(nil)
      end

      it 'loads cursor last event metadata' do
        event_log = create(:geo_event_log)
        allow(status).to receive(:current_cursor_last_event_id).and_return(event_log.id)

        status.send(:load_secondary_or_org_migration_target_data)

        expect(status.cursor_last_event_id).to eq(event_log.id)
        expect(status.cursor_last_event_date).to be_within(0.001.seconds).of(event_log.created_at)
      end

      it 'loads database replication lag' do
        allow_next_instance_of(Gitlab::Geo::HealthCheck) do |health_check|
          allow(health_check).to receive(:db_replication_lag_seconds).and_return(5)
        end

        status.send(:load_secondary_or_org_migration_target_data)

        expect(status.db_replication_lag_seconds).to eq(5)
      end
    end

    context 'when on an org migration target node' do
      before do
        stub_feature_flags(org_migration_target_cell: true)
        allow(Gitlab::Geo).to receive(:secondary?).and_return(false)
        stub_current_geo_node(secondary)
        allow(status).to receive(:load_secondary_ssf_replicable_data)
        allow(status).to receive(:load_secondary_usage_data)
        allow(status).to receive(:current_cursor_last_event_id).and_return(nil)
      end

      it 'loads cursor last event metadata' do
        event_log = create(:geo_event_log)
        allow(status).to receive(:current_cursor_last_event_id).and_return(event_log.id)

        status.send(:load_secondary_or_org_migration_target_data)

        expect(status.cursor_last_event_id).to eq(event_log.id)
        expect(status.cursor_last_event_date).to be_within(0.001.seconds).of(event_log.created_at)
      end

      it 'does not load database replication lag' do
        allow_next_instance_of(Gitlab::Geo::HealthCheck) do |health_check|
          allow(health_check).to receive(:db_replication_lag_seconds).and_return(1000)
        end

        status.send(:load_secondary_or_org_migration_target_data)

        expect(status.db_replication_lag_seconds).to be_nil
      end
    end
  end

  describe '#version' do
    it { expect(status.version).to eq(Gitlab::VERSION) }
  end

  describe '#revision' do
    it { expect(status.revision).to eq(Gitlab.revision) }
  end

  describe '#[]' do
    it 'returns values for each attribute' do
      expect(status[:project_repositories_count]).to eq(0)
      expect(status[:projects_count]).to be_nil
    end

    it 'raises an error for invalid attributes' do
      expect { status[:testme] }.to raise_error(NoMethodError)
    end
  end

  shared_examples 'timestamp parameters' do |timestamp_column, date_column|
    it 'returns the value it was assigned via UNIX timestamp' do
      now = Time.current.beginning_of_day.utc
      status.update_attribute(timestamp_column, now.to_i)

      expect(status.public_send(date_column)).to eq(now)
      expect(status.public_send(timestamp_column)).to eq(now.to_i)
    end
  end

  describe '#last_successful_status_check_timestamp' do
    it_behaves_like 'timestamp parameters', :last_successful_status_check_timestamp, :last_successful_status_check_at
  end

  describe '#last_event_timestamp' do
    it_behaves_like 'timestamp parameters', :last_event_timestamp, :last_event_date
  end

  describe '#cursor_last_event_timestamp' do
    it_behaves_like 'timestamp parameters', :cursor_last_event_timestamp, :cursor_last_event_date
  end

  describe '#storage_shards' do
    it "returns the current node's shard config" do
      expect(status[:storage_shards].as_json).to eq(StorageShard.all.as_json)
    end
  end

  describe '#storage_shards_match?' do
    it 'returns false if no shard data is available for secondary' do
      stub_primary_node
      stub_current_geo_node(secondary)

      status = create(:geo_node_status, geo_node: secondary,
        storage_configuration_digest: 'bc11119c101846c20367fff34ce9fffa9b05aab8')

      expect(status.storage_shards_match?).to be false
    end

    it 'returns true even if no shard data is available for secondary' do
      stub_secondary_node
      stub_current_geo_node(primary)

      status = create(:geo_node_status, geo_node: primary,
        storage_configuration_digest: 'bc11119c101846c20367fff34ce9fffa9b05aab8')

      expect(status.storage_shards_match?).to be true
    end

    it 'returns false if the storage shards do not match' do
      stub_primary_node
      stub_current_geo_node(secondary)
      create(:geo_node_status, geo_node: primary,
        storage_configuration_digest: 'aea7849c10b886c202676ff34ce9fdf0940567b8')

      status = create(:geo_node_status, geo_node: secondary,
        storage_configuration_digest: 'bc11119c101846c20367fff34ce9fffa9b05aab8')

      expect(status.storage_shards_match?).to be false
    end
  end

  describe '#projects_count' do
    it 'returns nil on a primary site' do
      stub_current_geo_node(primary)

      expect(status.projects_count).to be_nil
    end

    it 'returns nil on a secondary site' do
      stub_current_geo_node(secondary)

      create(:geo_project_repository_registry, :synced, project: project_1)
      create(:geo_project_repository_registry, project: project_3)

      expect(status.projects_count).to be_nil
    end
  end

  describe '#repositories_count' do
    it 'counts the number of project repositories on a primary site' do
      stub_current_geo_node(primary)

      expect(status.repositories_count).to eq 4
    end

    it 'counts the number of project repository registries on a secondary site' do
      stub_current_geo_node(secondary)

      create(:geo_project_repository_registry, :synced, project: project_1)
      create(:geo_project_repository_registry, project: project_3)

      expect(status.repositories_count).to eq 2
    end
  end

  describe '#repositories_checked_count' do
    before do
      stub_application_setting(repository_checks_enabled: true)
    end

    context 'when current is a Geo primary' do
      before do
        stub_current_geo_node(primary)
      end

      it 'counts the number of repo checked projects' do
        project_1.update!(last_repository_check_at: 2.minutes.ago)
        project_2.update!(last_repository_check_at: 7.minutes.ago)

        expect(status.repositories_checked_count).to be_nil
      end
    end

    context 'when current is a Geo secondary' do
      before do
        stub_current_geo_node(secondary)
      end

      it 'returns nil' do
        project_1.update!(last_repository_check_at: 2.minutes.ago)
        project_2.update!(last_repository_check_at: 7.minutes.ago)

        expect(status.repositories_checked_count).to be_nil
      end
    end
  end

  describe '#repositories_checked_failed_count' do
    before do
      stub_application_setting(repository_checks_enabled: true)
    end

    context 'when current is a Geo primary' do
      before do
        stub_current_geo_node(primary)
      end

      it 'counts the number of repo check failed projects' do
        project_1.update!(last_repository_check_at: 2.minutes.ago, last_repository_check_failed: true)
        project_2.update!(last_repository_check_at: 7.minutes.ago, last_repository_check_failed: false)

        expect(status.repositories_checked_failed_count).to be_nil
      end
    end

    context 'when current is a Geo secondary' do
      before do
        stub_current_geo_node(secondary)
      end

      it 'returns nil' do
        project_1.update!(last_repository_check_at: 2.minutes.ago, last_repository_check_failed: true)
        project_2.update!(last_repository_check_at: 7.minutes.ago, last_repository_check_failed: false)

        expect(status.repositories_checked_failed_count).to be_nil
      end
    end
  end

  context 'for secondary usage data' do
    shared_examples_for 'a field from secondary_usage_data' do |field|
      describe '#load_secondary_usage_data' do
        it 'loads the latest data from Geo::SecondaryUsageData' do
          data = create(:geo_secondary_usage_data)

          expect(described_class.current_node_status.status[field]).to eq(data.payload[field])
        end

        it 'reports nil if there is no collected data in Geo::SecondaryUsageData' do
          expect(status.status[field]).to be_nil
        end
      end
    end

    described_class.usage_data_fields.each do |field|
      describe "##{field}" do
        it_behaves_like 'a field from secondary_usage_data', field
      end
    end
  end

  context 'for Replicator stats' do
    before_all do
      Project.delete_all
    end

    before do
      stub_geo_setting(registry_replication: { enabled: true })
      stub_container_registry_config(enabled: true)
      stub_feature_flags(geo_job_artifact_verification_summaries: false)

      stub_const('Gitlab::Geo::REPLICATOR_CLASSES', [replicator])
    end

    where(
      replicator: Gitlab::Geo::REPLICATOR_CLASSES
    )

    with_them do
      let(:registry_class) { replicator.registry_class }
      let(:replicable_name) { replicator.replicable_name_plural }
      let(:model_factory) { model_class_factory_name(registry_class) }
      let(:registry_factory) { registry_factory_name(registry_class) }

      context 'for replication' do
        context 'on the primary' do
          before do
            stub_current_geo_node(primary)
          end

          describe '#<replicable_name>_count' do
            let(:replicable_count_method) { "#{replicable_name}_count" }

            context 'when replication is enabled' do
              before do
                allow(replicator).to receive(:replication_enabled?).and_return(true)
              end

              context 'when there are replicables' do
                before do
                  allow(replicator).to receive(:primary_total_count).and_return(2)
                end

                it 'returns the number of available replicables on primary' do
                  expect(status.send(replicable_count_method)).to eq(2)
                end
              end

              context 'when there are no replicables' do
                it 'returns 0' do
                  expect(status.send(replicable_count_method)).to eq(0)
                end
              end
            end

            context 'when replication is disabled' do
              before do
                allow(replicator).to receive(:replication_enabled?).and_return(false)
              end

              context 'and primary checksumming is enabled' do
                before do
                  allow(replicator).to receive(:verification_enabled?).and_return(true)
                end

                context 'when there are replicables' do
                  before do
                    allow(replicator).to receive(:primary_total_count).and_return(2)
                  end

                  it 'returns the number of available replicables on primary' do
                    expect(status.send(replicable_count_method)).to eq(2)
                  end
                end

                context 'when there are no replicables' do
                  it 'returns 0' do
                    expect(status.send(replicable_count_method)).to eq(0)
                  end
                end
              end

              context 'and primary checksumming is disabled' do
                before do
                  allow(replicator).to receive(:verification_enabled?).and_return(false)
                end

                it 'returns nil' do
                  expect(status.send(replicable_count_method)).to be_nil
                end
              end
            end
          end
        end

        context 'on the secondary' do
          let(:registry_count_method) { "#{replicable_name}_registry_count" }
          let(:failed_count_method) { "#{replicable_name}_failed_count" }
          let(:synced_count_method) { "#{replicable_name}_synced_count" }
          let(:synced_in_percentage_method) { "#{replicable_name}_synced_in_percentage" }
          let(:oldest_unsynced_time_method) { "#{replicable_name}_oldest_unsynced_time" }

          before do
            stub_current_geo_node(secondary)
          end

          describe '#<replicable_name>_(registry|synced|failed)_count' do
            context 'when there are registries' do
              before do
                create_registry_without_model_record(:failed, registry_class: registry_class)
                create_registry_without_model_record(:failed, registry_class: registry_class)
                create_registry_without_model_record(:synced, registry_class: registry_class)
              end

              it 'returns the right counts', :aggregate_failures do
                expect(status.send(registry_count_method)).to eq(3)

                expect(status.send(failed_count_method)).to eq(2)
                expect(status.send(synced_count_method)).to eq(1)

                expect(status.send(synced_in_percentage_method)).to be_within(0.01).of(33.33)
              end
            end

            context 'when there is an unsynced registry' do
              before do
                # Uses a real model record, because the timestamps are read from the model table.
                create(registry_factory, :failed)
              end

              it 'sets the oldest_unsynced_time' do
                expect(status.send(oldest_unsynced_time_method)).to be_positive
              end
            end

            context 'when there are no registries' do
              it 'returns 0', :aggregate_failures do
                expect(status.send(registry_count_method)).to eq(0)

                expect(status.send(failed_count_method)).to eq(0)
                expect(status.send(synced_count_method)).to eq(0)

                expect(status.send(synced_in_percentage_method)).to eq(0)
                expect(status.send(oldest_unsynced_time_method)).to eq(-1)
              end
            end
          end
        end
      end

      context 'for verification' do
        context 'on the primary' do
          let(:checksummed_count_method) { "#{replicable_name}_checksummed_count" }
          let(:replicable_count_method) { "#{replicable_name}_count" }
          let(:checksum_failed_count_method) { "#{replicable_name}_checksum_failed_count" }

          before do
            stub_current_geo_node(primary)
          end

          context 'when verification is enabled' do
            before do
              allow(replicator).to receive(:verification_enabled?).and_return(true)
            end

            context 'when there are replicables' do
              before do
                create(model_factory) # rubocop:disable Rails/SaveBang -- FactoryBot create, not ActiveRecord
                create_list(model_factory, 2, :verification_succeeded)
                create(model_factory, :verification_failed)
              end

              it 'returns the right counts', :aggregate_failures do
                expect(status.send(replicable_count_method)).to eq(4)
                expect(status.send(checksummed_count_method)).to eq(2)
                expect(status.send(checksum_failed_count_method)).to eq(1)
              end
            end

            context 'when there are no replicables' do
              it 'returns 0', :aggregate_failures do
                expect(status.send(checksummed_count_method)).to eq(0)
                expect(status.send(checksum_failed_count_method)).to eq(0)
              end
            end
          end

          context 'when verification is disabled' do
            before do
              allow(replicator).to receive(:verification_enabled?).and_return(false)
            end

            it 'returns nil', :aggregate_failures do
              expect(status.send(checksummed_count_method)).to be_nil
              expect(status.send(checksum_failed_count_method)).to be_nil
            end
          end
        end

        context 'on the secondary' do
          let(:verified_count_method) { "#{replicable_name}_verified_count" }
          let(:verification_failed_count_method) { "#{replicable_name}_verification_failed_count" }
          let(:verified_in_percentage_method) { "#{replicable_name}_verified_in_percentage" }

          before do
            stub_current_geo_node(secondary)
          end

          context 'when verification is enabled' do
            before do
              allow(replicator).to receive(:verification_enabled?).and_return(true)
            end

            context 'when there are replicables' do
              before do
                create_registry_without_model_record(:verification_succeeded, registry_class: registry_class)
                create_registry_without_model_record(:verification_succeeded, registry_class: registry_class)
                create_registry_without_model_record(:verification_failed, registry_class: registry_class)
              end

              it 'returns the right counts and percentage', :aggregate_failures do
                expect(status.send(verified_count_method)).to eq(2)
                expect(status.send(verification_failed_count_method)).to eq(1)
                expect(status.send(verified_in_percentage_method)).to be_within(0.01).of(66.67)
              end
            end

            context 'when there are no replicables' do
              it 'returns 0', :aggregate_failures do
                expect(status.send(verified_count_method)).to eq(0)
                expect(status.send(verification_failed_count_method)).to eq(0)
                expect(status.send(verified_in_percentage_method)).to eq(0)
              end
            end
          end

          context 'when verification is disabled' do
            before do
              allow(replicator).to receive(:verification_enabled?).and_return(false)
            end

            it 'returns nil', :aggregate_failures do
              expect(status.send(verified_count_method)).to be_nil
              expect(status.send(verification_failed_count_method)).to be_nil
              expect(status.send(verified_in_percentage_method)).to eq(0)
            end
          end
        end
      end
    end

    context 'for container repository verification' do
      let(:replicator) { Geo::ContainerRepositoryReplicator }

      before do
        stub_container_registry_config(enabled: false)
      end

      context 'on primary site' do
        before do
          stub_current_geo_node(primary)
        end

        it 'returns nil for container repository verification metrics' do
          create_list(:container_repository, 2)

          expect(status.container_repositories_count).to be_nil
          expect(status.container_repositories_checksum_total_count).to be_nil
          expect(status.container_repositories_checksummed_count).to be_nil
          expect(status.container_repositories_checksum_failed_count).to be_nil
          expect(status.container_repositories_verification_failed_count).to be_nil
        end
      end

      context 'on secondary site' do
        before do
          stub_current_geo_node(secondary)
        end

        it 'returns nil for container repository metrics' do
          container_repos = create_list(:container_repository, 2)
          create(:geo_container_repository_registry, :synced,
            container_repository: container_repos.first)

          expect(status.container_repositories_verified_count).to be_nil
          expect(status.container_repositories_verification_failed_count).to be_nil
          expect(status.container_repositories_registry_count).to be_nil
        end
      end
    end
  end

  context 'for the uploads aggregate' do
    let(:project_uploads) { Geo::ProjectUploadReplicator }
    let(:user_uploads) { Geo::UserUploadReplicator }
    let(:group_uploads) { Geo::GroupUploadReplicator }
    let(:legacy_enabled) { false }

    def stub_partition(replicator, enabled: true, **values)
      counts = values.slice(:registry_count, :synced_count, :failed_count, :verified_count,
        :verification_failed_count, :verification_total_count)
      allow(replicator).to receive_messages(replication_enabled?: enabled, verification_enabled?: enabled,
        registry_counts: counts, **values)
    end

    before do
      stub_const('Gitlab::Geo::REPLICATOR_CLASSES',
        [Geo::UploadReplicator, project_uploads, user_uploads, group_uploads])
      allow(Geo::UploadReplicator).to receive_messages(replication_enabled?: legacy_enabled,
        verification_enabled?: legacy_enabled)
    end

    context 'on the primary' do
      before do
        stub_current_geo_node(primary)

        stub_partition(project_uploads, primary_total_count: 10, checksummed_count: 7, checksum_failed_count: 2,
          checksum_total_count: 9)
        stub_partition(user_uploads, primary_total_count: 5, checksummed_count: 3, checksum_failed_count: 1,
          checksum_total_count: 4)
        stub_partition(group_uploads, enabled: false, primary_total_count: 100, checksummed_count: 100,
          checksum_failed_count: 100, checksum_total_count: 100)
      end

      it 'sums the enabled partition values', :aggregate_failures do
        expect(status.uploads_count).to eq(15)
        expect(status.uploads_checksummed_count).to eq(10)
        expect(status.uploads_checksum_failed_count).to eq(3)
        expect(status.uploads_checksum_total_count).to eq(13)
      end

      context 'when a partition value is nil because its query was canceled' do
        before do
          allow(user_uploads).to receive(:checksum_failed_count).and_raise(ActiveRecord::QueryCanceled)
        end

        it 'ignores the nil value', :aggregate_failures do
          expect(status.uploads_checksum_failed_count).to eq(2)
          expect(status.uploads_count).to eq(15)
        end
      end

      context 'when the legacy replicator is enabled' do
        let(:legacy_enabled) { true }

        before do
          allow(Geo::UploadReplicator).to receive_messages(primary_total_count: 1, checksummed_count: 1,
            checksum_failed_count: 0, checksum_total_count: 1)
        end

        it 'keeps the legacy values', :aggregate_failures do
          expect(status.uploads_count).to eq(1)
          expect(status.uploads_checksummed_count).to eq(1)
        end
      end

      context 'when only the legacy replicator verifies, through force primary checksumming' do
        before do
          allow(Geo::UploadReplicator).to receive_messages(verification_enabled?: true, primary_total_count: 21,
            checksummed_count: 17, checksum_failed_count: 4, checksum_total_count: 19)
        end

        it 'keeps the legacy values', :aggregate_failures do
          expect(status.uploads_count).to eq(21)
          expect(status.uploads_checksummed_count).to eq(17)
          expect(status.uploads_checksum_failed_count).to eq(4)
          expect(status.uploads_checksum_total_count).to eq(19)
        end
      end

      context 'when no partition is enabled' do
        before do
          stub_partition(project_uploads, enabled: false)
          stub_partition(user_uploads, enabled: false)
        end

        it 'leaves the fields unset', :aggregate_failures do
          expect(status.uploads_count).to be_nil
          expect(status.uploads_checksummed_count).to be_nil
        end
      end
    end

    context 'on the secondary' do
      let(:project_oldest_unsynced) { 1_700_000_200 }
      let(:user_oldest_unsynced) { 1_700_000_100 }

      before do
        stub_current_geo_node(secondary)
        create(:geo_node_status, geo_node: secondary, group_uploads_synced_count: 99,
          group_uploads_registry_count: 99, group_uploads_oldest_unsynced_time: 1)
        secondary.reload_status

        stub_partition(project_uploads, registry_count: 10, synced_count: 6, failed_count: 2, verified_count: 4,
          verification_failed_count: 1, verification_total_count: 8, oldest_unsynced: project_oldest_unsynced)
        stub_partition(user_uploads, registry_count: 30, synced_count: 24, failed_count: 1, verified_count: 20,
          verification_failed_count: 3, verification_total_count: 24, oldest_unsynced: user_oldest_unsynced)
        stub_partition(group_uploads, enabled: false, registry_count: 100, synced_count: 100, failed_count: 100,
          verified_count: 100, verification_failed_count: 100, verification_total_count: 100, oldest_unsynced: 1)
      end

      it 'sums the enabled partition values', :aggregate_failures do
        expect(status.uploads_registry_count).to eq(40)
        expect(status.uploads_count).to eq(40)
        expect(status.uploads_synced_count).to eq(30)
        expect(status.uploads_failed_count).to eq(3)
        expect(status.uploads_verified_count).to eq(24)
        expect(status.uploads_verification_failed_count).to eq(4)
        expect(status.uploads_verification_total_count).to eq(32)
      end

      it 'derives the percentages from the sums', :aggregate_failures do
        expect(status.uploads_synced_in_percentage).to eq(75.0)
        expect(status.uploads_verified_in_percentage).to eq(60.0)
      end

      it 'reports the oldest unsynced time across partitions' do
        expect(status.uploads_oldest_unsynced_time).to eq(user_oldest_unsynced)
      end

      context 'when one partition has nothing unsynced' do
        let(:user_oldest_unsynced) { -1 }

        it 'ignores the -1 sentinel' do
          expect(status.uploads_oldest_unsynced_time).to eq(project_oldest_unsynced)
        end
      end

      context 'when every partition has nothing unsynced' do
        let(:project_oldest_unsynced) { -1 }
        let(:user_oldest_unsynced) { -1 }

        it 'reports -1' do
          expect(status.uploads_oldest_unsynced_time).to eq(-1)
        end
      end

      context 'when a partition query is canceled' do
        before do
          allow(user_uploads).to receive(:registry_counts).and_raise(ActiveRecord::QueryCanceled)
        end

        it "ignores all of that partition's counts", :aggregate_failures do
          expect(status.uploads_registry_count).to eq(10)
          expect(status.uploads_synced_count).to eq(6)
          expect(status.uploads_failed_count).to eq(2)
        end

        context 'when geo_single_pass_registry_counts is disabled' do
          before do
            stub_feature_flags(geo_single_pass_registry_counts: false)
            allow(user_uploads).to receive(:failed_count).and_raise(ActiveRecord::QueryCanceled)
          end

          it 'ignores only the canceled count', :aggregate_failures do
            expect(status.uploads_failed_count).to eq(2)
            expect(status.uploads_synced_count).to eq(30)
          end
        end
      end

      context 'when the legacy replicator is enabled' do
        let(:legacy_enabled) { true }

        before do
          allow(Geo::UploadReplicator).to receive_messages(registry_count: 3, synced_count: 2, failed_count: 0,
            verified_count: 2, verification_failed_count: 0, verification_total_count: 3, oldest_unsynced: -1)
          allow(Geo::UploadReplicator).to receive(:registry_counts).and_return(
            registry_count: 3, synced_count: 2, failed_count: 0, verified_count: 2,
            verification_failed_count: 0, verification_total_count: 3)
        end

        it 'keeps the legacy values', :aggregate_failures do
          expect(status.uploads_registry_count).to eq(3)
          expect(status.uploads_synced_count).to eq(2)
          expect(status.uploads_oldest_unsynced_time).to eq(-1)
        end
      end

      context 'when no partition is enabled' do
        before do
          stub_partition(project_uploads, enabled: false)
          stub_partition(user_uploads, enabled: false)
        end

        it 'leaves the fields unset', :aggregate_failures do
          expect(status.uploads_registry_count).to be_nil
          expect(status.uploads_synced_count).to be_nil
          expect(status.uploads_oldest_unsynced_time).to be_nil
        end
      end
    end
  end

  describe '#load_data_from_current_node' do
    context 'on the primary' do
      before do
        stub_current_geo_node(primary)
      end

      it 'does not call JobArtifactRegistryFinder#registry_count' do
        expect_any_instance_of(Geo::JobArtifactRegistryFinder) do |instance|
          expect(instance).not_to receive(:registry_count)
        end

        status
      end
    end

    context 'on the secondary' do
      it 'returns data from the deprecated field if it is not defined in the status field' do
        status.write_attribute(:projects_count, 10)
        status.status = {}

        expect(status.projects_count).to eq 10
      end

      it 'sets data in the new status field' do
        status.projects_count = 10

        expect(status.projects_count).to eq 10
      end
    end

    context 'when status counters are converted into integers' do
      it 'returns integer value' do
        status.status = { "projects_count" => "10" }

        expect(status.projects_count).to eq 10
      end
    end

    context 'when status booleans are converted into booleans' do
      it 'returns boolean value' do
        status.status = { "container_repositories_replication_enabled" => "true" }

        expect(status.container_repositories_replication_enabled).to be true
      end
    end

    context 'when collecting the primary count metric', :use_clean_rails_memory_store_caching do
      let(:replicator) { Geo::JobArtifactReplicator }
      let(:status) { described_class.new }

      before do
        allow(replicator).to receive(:primary_total_count).and_return(7)
      end

      context 'when running inside the scheduled Sidekiq worker' do
        before do
          allow(Gitlab::Runtime).to receive(:sidekiq?).and_return(true)
        end

        it 'computes primary_total_count once within the cache window' do
          expect(status.send(:cached_primary_total_count, replicator)).to eq(7)
          expect(status.send(:cached_primary_total_count, replicator)).to eq(7)
          expect(replicator).to have_received(:primary_total_count).once
        end
      end

      context 'when called outside the scheduled Sidekiq worker (for example, a console)' do
        before do
          allow(Gitlab::Runtime).to receive(:sidekiq?).and_return(false)
        end

        it 'skips reading the cache and recomputes every call' do
          expect(status.send(:cached_primary_total_count, replicator)).to eq(7)
          expect(status.send(:cached_primary_total_count, replicator)).to eq(7)
          expect(replicator).to have_received(:primary_total_count).twice
        end

        it 'writes the fresh value back to the cache' do
          key = "geo:primary_total_count:#{replicator.replicable_name}"
          Rails.cache.write(key, 424_242, expires_in: described_class::PRIMARY_TOTAL_COUNT_CACHE_EXPIRY)

          status.send(:cached_primary_total_count, replicator)

          expect(Rails.cache.read(key)).to eq(7)
        end
      end
    end

    context 'when a primary metric query times out' do
      before do
        stub_current_geo_node(primary)
        stub_primary_site
        allow(Gitlab::Geo).to receive(:verification_enabled_replicator_classes)
                                .and_return([Geo::JobArtifactReplicator])
        allow(Geo::JobArtifactReplicator).to receive(:primary_total_count)
            .and_raise(ActiveRecord::QueryCanceled.new("ERROR: canceling statement due to statement timeout"))
        allow(Geo::JobArtifactReplicator).to receive(:checksummed_count)
            .and_return(42)
        allow(Gitlab::ErrorTracking).to receive(:track_exception)
      end

      it 'fails gracefully and continues collecting other metrics', :aggregate_failures do
        status # this triggers load_data_from_current_node

        # Failed counts are nil but following metrics are returned normally
        expect(status.job_artifacts_count).to be_nil
        expect(status.job_artifacts_checksummed_count).to eq(42)
      end

      it 'calls ErrorTracking for query cancellation errors' do
        status # this triggers load_data_from_current_node

        expect(Gitlab::ErrorTracking).to have_received(:track_exception)
            .with(instance_of(ActiveRecord::QueryCanceled), extra: { metric: 'job_artifacts_count' }).once
      end
    end

    context 'when a secondary metric query times out' do
      before do
        stub_feature_flags(geo_single_pass_registry_counts: false)
        stub_current_geo_node(secondary)
        stub_secondary_site
        allow(Gitlab::Geo).to receive(:replication_enabled_replicator_classes)
                                .and_return([Geo::JobArtifactReplicator])
        allow(Geo::JobArtifactReplicator).to receive(:registry_count)
            .and_raise(ActiveRecord::QueryCanceled.new("ERROR: canceling statement due to statement timeout"))
        allow(Geo::JobArtifactReplicator).to receive(:synced_count)
            .and_return(42)
        allow(Gitlab::ErrorTracking).to receive(:track_exception)
      end

      it 'fails gracefully and continues collecting other metrics', :aggregate_failures do
        status # this triggers load_data_from_current_node

        # Failed counts are nil but following metrics are returned normally
        expect(status.job_artifacts_count).to be_nil
        expect(status.job_artifacts_synced_count).to eq(42)
      end

      it 'calls ErrorTracking for query cancellation errors' do
        status # this triggers load_data_from_current_node

        # registry_count backs both the registry_count and count fields, so a
        # cancellation of that single query is reported for both field names.
        expect(Gitlab::ErrorTracking).to have_received(:track_exception)
            .with(
              instance_of(ActiveRecord::QueryCanceled),
              extra: { metric: 'job_artifacts_registry_count, job_artifacts_count' }
            ).once
      end
    end

    context 'when collecting the secondary counts in a single pass' do
      let(:replicator) { Geo::JobArtifactReplicator }
      let(:counts) do
        { registry_count: 9, synced_count: 5, failed_count: 2, verified_count: 3,
          verification_failed_count: 1, verification_total_count: 4 }
      end

      before do
        stub_current_geo_node(secondary)
        stub_secondary_site
        allow(Gitlab::Geo).to receive(:replication_enabled_replicator_classes).and_return([replicator])
        allow(replicator).to receive(:registry_counts).and_return(counts)
      end

      it 'calls registry_counts once and sets all the fields', :aggregate_failures do
        expect(replicator).to receive(:registry_counts).once.and_return(counts)
        expect(replicator).not_to receive(:registry_count)
        expect(replicator).not_to receive(:synced_count)

        expect(status.job_artifacts_registry_count).to eq(9)
        expect(status.job_artifacts_count).to eq(9)
        expect(status.job_artifacts_synced_count).to eq(5)
        expect(status.job_artifacts_failed_count).to eq(2)
        expect(status.job_artifacts_verified_count).to eq(3)
        expect(status.job_artifacts_verification_failed_count).to eq(1)
        expect(status.job_artifacts_verification_total_count).to eq(4)
      end

      context 'when registry_counts is canceled by the statement timeout' do
        before do
          allow(replicator).to receive(:registry_counts)
            .and_raise(ActiveRecord::QueryCanceled.new('ERROR: canceling statement due to statement timeout'))
          allow(replicator).to receive(:oldest_unsynced).and_return(nil)
          allow(Gitlab::ErrorTracking).to receive(:track_exception)
        end

        it 'fails gracefully and tracks the exception', :aggregate_failures do
          expect(status.job_artifacts_count).to be_nil
          expect(status.job_artifacts_synced_count).to be_nil
          expect(Gitlab::ErrorTracking).to have_received(:track_exception).with(
            instance_of(ActiveRecord::QueryCanceled),
            extra: { metric: %w[count registry_count synced_count failed_count verified_count
              verification_failed_count verification_total_count].map { |name| "job_artifacts_#{name}" }.join(', ') }
          ).once
        end
      end

      context 'when approaching the job TTL' do
        it 'raises before running the grouped count' do
          status = secondary.find_or_build_status
          status.started_at = 55.minutes.ago
          status.timeout = 1.hour

          expect(replicator).not_to receive(:registry_counts)
          expect { status.load_data_from_current_node }.to raise_error(Geo::Errors::StatusTimeoutError)
        end
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(geo_single_pass_registry_counts: false)
        end

        it 'uses the individual count methods', :aggregate_failures do
          create_list(registry_factory_name(Geo::JobArtifactRegistry), 2)

          expect(replicator).not_to receive(:registry_counts)
          %i[registry_count synced_count failed_count verified_count verification_failed_count
            verification_total_count].each do |method|
            expect(replicator).to receive(method).once.and_call_original
          end

          expect(status.job_artifacts_registry_count).to eq(2)
          expect(status.job_artifacts_count).to eq(2)
        end
      end
    end

    context 'when collecting the secondary registry_count metric' do
      before do
        stub_feature_flags(geo_single_pass_registry_counts: false)
        stub_current_geo_node(secondary)
        stub_secondary_site
        allow(Gitlab::Geo).to receive(:replication_enabled_replicator_classes)
                                .and_return([Geo::JobArtifactReplicator])
      end

      it 'sets count to the same value as registry_count' do
        create_list(registry_factory_name(Geo::JobArtifactRegistry), 2)

        expect(Geo::JobArtifactReplicator).to receive(:registry_count).once.and_call_original

        expect(status.job_artifacts_registry_count).to eq(2)
        expect(status.job_artifacts_count).to eq(status.job_artifacts_registry_count)
      end
    end

    describe '#collect_metric' do
      let(:status) { described_class.new }

      it 'assigns the metric to a single field' do
        status.send(:collect_metric, Geo::JobArtifactReplicator, :registry_count) { 5 }

        expect(status.job_artifacts_registry_count).to eq(5)
      end

      it 'assigns the same value to multiple fields, evaluating the block once' do
        call_count = 0

        status.send(:collect_metric, Geo::JobArtifactReplicator, :registry_count, :count) do
          call_count += 1
          5
        end

        expect(call_count).to eq(1)
        expect(status.job_artifacts_registry_count).to eq(5)
        expect(status.job_artifacts_count).to eq(5)
      end
    end

    context 'when approaching job TTL when called from metrics worker' do
      let(:started_at) { 55.minutes.ago } # With 1 hour TTL and 10 min buffer
      let(:timeout) { 1.hour }

      before do
        stub_current_geo_node(primary)
        stub_primary_site
        allow(Gitlab::Geo).to receive(:verification_enabled_replicator_classes)
                                .and_return([Geo::JobArtifactReplicator])
        allow(Gitlab::ErrorTracking).to receive(:track_and_raise_exception).and_call_original
      end

      it 'raises error and stops collecting metrics', :aggregate_failures do
        status = primary.find_or_build_status
        status.started_at = started_at
        status.timeout = timeout

        expect { status.load_data_from_current_node }
          .to raise_error(Geo::Errors::StatusTimeoutError)
      end

      it 'continues collecting metrics when not from metrics worker' do
        status = primary.find_or_build_status
        status.started_at = nil
        status.timeout = nil

        expect { status.load_data_from_current_node }.not_to raise_error
      end

      it 'tracks the error before raising' do
        status = primary.find_or_build_status
        status.started_at = started_at
        status.timeout = timeout

        expect { status.load_data_from_current_node }
          .to raise_error(Geo::Errors::StatusTimeoutError)

        expect(Gitlab::ErrorTracking).to have_received(:track_and_raise_exception)
                                           .with(
                                             instance_of(Geo::Errors::StatusTimeoutError),
                                             extra: hash_including(
                                               time_elapsed: kind_of(Float),
                                               timeout: timeout,
                                               assumed_query_timeout: 10.minutes
                                             )
                                           )
      end
    end
  end
end
