# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Geo::HealthCheck, :geo, feature_category: :geo_replication do
  include ::EE::GeoHelpers
  using RSpec::Parameterized::TableSyntax

  # freeze: true catches accidental mutation causing state leakage across tests.
  # See https://gitlab.com/gitlab-org/gitlab/-/issues/590041

  let_it_be(:secondary, freeze: true) { create(:geo_node) }

  describe '#perform_checks' do
    before do
      stub_current_geo_node(secondary)
    end

    context 'when an exception is raised' do
      it 'catches the exception nicely and returns the message' do
        allow(Gitlab::Geo).to receive(:secondary?).and_raise('Uh oh')

        expect(subject.perform_checks).to eq('Uh oh')
      end
    end

    context 'with PostgreSQL' do
      context 'on the primary node' do
        it 'returns an empty string' do
          allow(Gitlab::Geo).to receive(:secondary?).and_return(false)

          expect(subject.perform_checks).to be_blank
        end
      end

      context 'on the secondary node' do
        let(:geo_database_configured) { true }
        let(:db_read_only) { true }

        before do
          allow(Gitlab::Geo).to receive(:secondary?).and_return(true)
          allow(Gitlab::Geo).to receive(:geo_database_configured?) { geo_database_configured }
          allow(ApplicationRecord.database).to receive(:recovery?) { db_read_only }
        end

        after do
          unstub_geo_database_configured
        end

        context 'when the Geo tracking DB is not configured' do
          let(:geo_database_configured) { false }

          it 'returns an error' do
            expect(subject.perform_checks).to include('Geo database configuration file is missing')
          end
        end

        context 'when reusing an existing tracking database' do
          it 'returns an error when event_log_state is older than current node created_at' do
            create(:geo_event_log_state, created_at: 3.months.ago)

            expect(subject.perform_checks).to include('An existing tracking database cannot be reused.')
          end
        end

        context 'when the database is writable' do
          let(:db_read_only) { false }

          before do
            stub_feature_flags(geo_postgresql_replication_agnostic: false)
          end

          it 'returns an error' do
            expect(subject.perform_checks).to include('Geo node has a database that is writable which is an indication it is not configured for replication with the primary node.')
          end
        end

        context 'when logical replication is in use' do
          let(:db_read_only) { false }
          let(:logical) do
            instance_double(described_class::Logical, problems: problems)
          end

          let(:problems) { [] }

          before do
            stub_feature_flags(geo_postgresql_replication_agnostic: true)
            allow(described_class::Logical).to receive(:new).with(subject).and_return(logical)
          end

          context 'when replication is healthy' do
            it 'returns an empty string' do
              expect(subject.perform_checks).to eq('')
            end

            it 'returns an error if the Geo database is not fully migrated' do
              allow(subject).to receive_messages(database_version: '20170101', migration_version: '20170201')

              expect(subject.perform_checks).to include('Geo database version (20170101) does not match latest migration (20170201)')
            end
          end

          context 'when there are several problems' do
            let(:problems) { %w[first second] }

            it 'returns all of them, one per line, before the Geo database version check' do
              allow(subject).to receive_messages(database_version: '20170101', migration_version: '20170201')

              expect(subject.perform_checks).to eq("first\nsecond")
            end
          end

          it 'does not run the streaming checks' do
            expect(described_class::Streaming).not_to receive(:new)

            subject.perform_checks
          end
        end

        context 'when the database is a standby' do
          let(:streaming) { instance_double(described_class::Streaming, problems: problems) }
          let(:problems) { [] }

          before do
            allow(described_class::Streaming).to receive(:new).and_return(streaming)
          end

          context 'when replication is healthy' do
            it 'returns an empty string' do
              expect(subject.perform_checks).to be_blank
            end

            it 'returns an error if the Geo database is not fully migrated' do
              allow(subject).to receive_messages(database_version: '20170101', migration_version: '20170201')

              message = subject.perform_checks

              expect(message).to include('Geo database version (20170101) does not match latest migration (20170201)')
              expect(message).to include('gitlab-rake db:migrate:geo')
            end
          end

          context 'when replication is not working' do
            let(:problems) { [described_class::Streaming::NOT_REPLICATING_MESSAGE] }

            where(flag_enabled: [true, false])

            with_them do
              it 'reports it, with the flag on or off, without reading subscriptions' do
                stub_feature_flags(geo_postgresql_replication_agnostic: flag_enabled)

                expect(Gitlab::Geo::LogicalReplication::SubscriberStatus).not_to receive(:new)

                expect(subject.perform_checks).to eq(described_class::Streaming::NOT_REPLICATING_MESSAGE)
              end
            end
          end
        end
      end
    end
  end

  describe '#replication' do
    before do
      allow(subject).to receive(:logical_replication_mode?).and_return(logical_replication_mode)
    end

    context 'when logical replication is in use' do
      let(:logical_replication_mode) { true }

      it 'returns the logical replication checks' do
        expect(subject.replication).to be_a(described_class::Logical)
      end
    end

    context 'when logical replication is not in use' do
      let(:logical_replication_mode) { false }

      it 'returns the streaming replication checks, built once' do
        replication = subject.replication

        expect(replication).to be_a(described_class::Streaming)
        expect(subject.replication).to be(replication)
      end
    end
  end

  describe 'replication delegation' do
    let(:replication) do
      instance_double(described_class::Streaming, enabled?: true, working?: false, lag_seconds: 7)
    end

    before do
      allow(subject).to receive(:replication).and_return(replication)
    end

    it 'delegates to the replication in use' do
      expect(subject.replication_enabled?).to be(true)
      expect(subject.replication_working?).to be(false)
      expect(subject.db_replication_lag_seconds).to eq(7)
    end
  end

  describe '#logical_replication_mode?' do
    before do
      stub_current_geo_node(secondary)
    end

    context 'when feature flag is enabled and database is not in recovery' do
      before do
        stub_feature_flags(geo_postgresql_replication_agnostic: true)
        allow(ApplicationRecord.database).to receive(:recovery?).and_return(false)
      end

      it 'returns true' do
        expect(subject.logical_replication_mode?).to be true
      end

      it 'checks for recovery once per instance' do
        2.times { subject.logical_replication_mode? }

        expect(ApplicationRecord.database).to have_received(:recovery?).once
      end
    end

    context 'when feature flag is disabled' do
      before do
        stub_feature_flags(geo_postgresql_replication_agnostic: false)
        allow(ApplicationRecord.database).to receive(:recovery?).and_return(false)
      end

      it 'returns false' do
        expect(subject.logical_replication_mode?).to be false
      end
    end

    context 'when database is in recovery (streaming replication)' do
      before do
        stub_feature_flags(geo_postgresql_replication_agnostic: true)
        allow(ApplicationRecord.database).to receive(:recovery?).and_return(true)
      end

      it 'returns false' do
        expect(subject.logical_replication_mode?).to be false
      end
    end

    context 'when the site is not a secondary' do
      before do
        stub_current_geo_node(create(:geo_node, :primary))
        stub_feature_flags(geo_postgresql_replication_agnostic: true)
        allow(ApplicationRecord.database).to receive(:recovery?).and_return(false)
      end

      it 'returns false' do
        expect(subject.logical_replication_mode?).to be false
      end
    end
  end

  describe '#tracking_database_needs_migration?' do
    let(:migration_context) { instance_double(ActiveRecord::MigrationContext) }
    let(:connection_pool) do
      instance_double(ActiveRecord::ConnectionAdapters::ConnectionPool, migration_context: migration_context)
    end

    before do
      allow(::Geo::TrackingBase).to receive_message_chain(:connection, :pool).and_return(connection_pool)
    end

    it 'is true when the tracking database has pending migrations' do
      allow(migration_context).to receive(:needs_migration?).and_return(true)

      expect(subject.tracking_database_needs_migration?).to be(true)
    end

    it 'is false when the tracking database is up to date' do
      allow(migration_context).to receive(:needs_migration?).and_return(false)

      expect(subject.tracking_database_needs_migration?).to be(false)
    end
  end

  describe '#pending_migration_databases' do
    let(:migration_context) { instance_double(ActiveRecord::MigrationContext) }
    let(:connection_pool) { instance_double(ActiveRecord::ConnectionAdapters::ConnectionPool, migration_context: migration_context) }
    let(:base_model) { class_double(ApplicationRecord, connection_pool: connection_pool) }

    before do
      allow(Gitlab::Database).to receive(:database_base_models).and_return({ main: base_model })
    end

    it 'returns databases with pending migrations' do
      allow(migration_context).to receive(:needs_migration?).and_return(true)

      expect(subject.pending_migration_databases).to eq([:main])
    end

    it 'returns empty array when all databases are up to date' do
      allow(migration_context).to receive(:needs_migration?).and_return(false)

      expect(subject.pending_migration_databases).to be_empty
    end

    it 'excludes unconfigured databases' do
      allow(Gitlab::Database).to receive(:database_base_models).and_return({ main: base_model, ci: nil })
      allow(migration_context).to receive(:needs_migration?).and_return(true)

      expect(subject.pending_migration_databases).to eq([:main])
    end
  end
end
