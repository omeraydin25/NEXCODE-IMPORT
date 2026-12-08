# frozen_string_literal: true

# Include these shared examples in BlobReplicatorStrategy,
# RepositoryReplicatorStrategy, etc.
#
# Required let variables:
#
#   - `replicator` should be an instance of the Replicator class being tested, e.g. PackageFileReplicator
#   - 'event_name' should be the event_name to enqueue a replicable synchronization
#   - `model_record` should be a valid instance of the model class. It may be unpersisted.
#   - `primary` should be the primary GeoNode
#   - `secondary` should be a secondary GeoNode
#
RSpec.shared_examples 'a replicator' do
  include EE::GeoHelpers

  context 'Geo node status' do
    context 'on a primary site' do
      let_it_be(:model_class_factory, freeze: false) { model_class_factory_name(described_class.registry_class) }
      let_it_be(:replicables, freeze: false) { create_list(model_class_factory, 2) }

      describe '.primary_total_count' do
        before do
          # We disable the transaction_open? check because Gitlab::Database::BatchCounter.batch_count
          # is not allowed within a transaction but all RSpec tests run inside of a transaction.
          stub_batch_counter_transaction_open_check
        end

        it 'returns the number of available replicables on primary' do
          expect(described_class.primary_total_count).to eq(2)
        end
      end
    end

    context 'on a secondary site' do
      let_it_be(:registry_factory, freeze: false) { registry_factory_name(described_class.registry_class) }

      before do
        create(registry_factory, :synced)
        create(registry_factory) # rubocop: disable Rails/SaveBang
        create(registry_factory, :failed)
      end

      describe '.registry_count' do
        before do
          # We disable the transaction_open? check because Gitlab::Database::BatchCounter.batch_count
          # is not allowed within a transaction but all RSpec tests run inside of a transaction.
          stub_batch_counter_transaction_open_check
        end

        it 'returns the number of registries on secondary' do
          expect(described_class.registry_count).to eq(3)
        end
      end

      describe '.synced_count' do
        before do
          # We disable the transaction_open? check because Gitlab::Database::BatchCounter.batch_count
          # is not allowed within a transaction but all RSpec tests run inside of a transaction.
          stub_batch_counter_transaction_open_check
        end

        it 'returns the number of synced items on secondary' do
          expect(described_class.synced_count).to eq(1)
        end
      end

      describe '.failed_count' do
        before do
          # We disable the transaction_open? check because Gitlab::Database::BatchCounter.batch_count
          # is not allowed within a transaction but all RSpec tests run inside of a transaction.
          stub_batch_counter_transaction_open_check
        end

        it 'returns the number of failed items on secondary' do
          expect(described_class.failed_count).to eq(1)
        end
      end

      describe '.registry_counts' do
        let(:verification_states) { ::Geo::VerificationState::VERIFICATION_STATE_VALUES }

        before do
          stub_batch_counter_transaction_open_check

          # Synced registries: 1 verified, 1 verification failed, 1 verification disabled, plus the one above
          [:verification_succeeded, :verification_failed, :verification_disabled].each do |verification_state|
            registry = create(registry_factory, :synced)
            registry.update_column(:verification_state, verification_states[verification_state])
          end

          # A failed registry must not count towards verification, whatever its verification state
          failed = create(registry_factory, :failed)
          failed.update_column(:verification_state, verification_states[:verification_succeeded])
        end

        context 'when verification is enabled' do
          before do
            allow(described_class).to receive(:verification_enabled?).and_return(true)
          end

          it 'returns all counts from one grouped pass' do
            expect(described_class.registry_counts).to eq(
              registry_count: 7,
              synced_count: 4,
              failed_count: 2,
              verified_count: 1,
              verification_failed_count: 1,
              verification_total_count: 3
            )
          end

          it 'runs a single grouped count whose end bound has no WHERE clause' do
            queries = ActiveRecord::QueryRecorder.new { described_class.registry_counts }.log

            expect(queries.grep(/GROUP BY/).size).to eq(1)
            expect(queries.grep(/SELECT MAX\(/).first).not_to include('WHERE')
          end

          it 'returns -1 for every count when the batch counter gives up' do
            allow(described_class).to receive(:batch_count).and_return(-1)

            expect(described_class.registry_counts.values).to all(eq(-1))
          end
        end

        context 'when verification is disabled' do
          before do
            allow(described_class).to receive(:verification_enabled?).and_return(false)
          end

          it 'returns nil verification counts' do
            expect(described_class.registry_counts).to eq(
              registry_count: 7,
              synced_count: 4,
              failed_count: 2,
              verified_count: nil,
              verification_failed_count: nil,
              verification_total_count: nil
            )
          end

          it 'keeps verification counts nil when the batch counter gives up' do
            allow(described_class).to receive(:batch_count).and_return(-1)

            expect(described_class.registry_counts).to eq(
              registry_count: -1,
              synced_count: -1,
              failed_count: -1,
              verified_count: nil,
              verification_failed_count: nil,
              verification_total_count: nil
            )
          end
        end
      end
    end
  end

  context 'when replicator is Geo::RegistrySyncWorker compatible' do
    it 'has "created" and "deleted" events' do
      expect(described_class).to be_event_supported(:created)
      expect(described_class).to be_event_supported(:deleted)
    end
  end

  describe '#sync' do
    context 'when the model record has been deleted on the primary' do
      before do
        stub_current_geo_node(secondary)
        # Persist the model record and create the registry before stubbing,
        # otherwise the registry cannot be saved due to NOT NULL constraints.
        model_record.save!
        replicator.registry.save!
        allow(replicator).to receive(:model_record)
          .and_raise(ActiveRecord::RecordNotFound)
      end

      it 'does not raise an error' do
        expect { replicator.sync }.not_to raise_error
      end

      it 'marks the registry as failed' do
        replicator.sync

        expected_message = 'The source record was not found. ' \
          'It was likely removed from the primary site before this sync could complete.'
        expect(replicator.registry.reload).to have_attributes(
          state: described_class.registry_class::STATE_VALUES[:failed],
          last_sync_failure: expected_message
        )
      end

      it 'logs the record not found message' do
        expect(replicator).to receive(:log_info).with(
          "Couldn't find #{described_class.model} with 'id'=#{model_record.id}",
          replicable_name: replicator.replicable_name,
          model_record_id: model_record.id
        )

        replicator.sync
      end
    end
  end

  context 'when replicator enqueues a sync event' do
    specify do
      # Match the payload exactly against the replicator's own event_params (correlation_id is
      # dynamic) so unexpected keys are caught, while partitioned replicators that legitimately
      # add a partition key still pass.
      expect(Geo::EventWorker).to receive(:perform_async).with(
        replicator.replicable_name,
        event_name,
        replicator.event_params.merge('correlation_id' => an_instance_of(String))
      )

      replicator.enqueue_sync
    end
  end
end
