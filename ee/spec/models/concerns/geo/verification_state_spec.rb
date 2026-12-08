# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::VerificationState, feature_category: :geo_replication do
  include ::EE::GeoHelpers

  let_it_be(:primary_node, freeze: true) { create(:geo_node, :primary) }
  let_it_be(:secondary_node, freeze: true) { create(:geo_node, :secondary) }

  context 'for model classes' do
    before do
      stub_current_geo_node(primary_node)
    end

    context 'with a dummy model and its state table' do
      before_all do
        create_dummy_verifiable_model_tables
      end

      after(:all) do
        drop_dummy_verifiable_model_tables
      end

      before do
        stub_dummy_replicator_class(model_class: 'DummyVerifiableModel')
        stub_dummy_verifiable_model_class
        stub_dummy_replication_feature_flag
        stub_dummy_verification_feature_flag
      end

      subject(:model_record) { DummyVerifiableModel.new }

      # @note Loads the state now, as a separate worker would, so later writes elsewhere do not update it.
      def load_worker_copy(record)
        DummyVerifiableModel.includes(:dummy_verifiable_model_state).find(record.id)
      end

      def create_with_state(**state_attributes)
        DummyVerifiableModel.new.tap { |record| record.update!(state_attributes) }
      end

      context 'state machine' do
        before do
          model_record.save!
        end

        context 'when failed' do
          before do
            model_record.verification_started
            model_record.verification_failed_with_message!('foo')
          end

          context 'and transitioning to pending' do
            it 'marks verification as pending' do
              model_record.verification_pending!

              expect(model_record.reload.verification_pending?).to be_truthy
            end

            it 'does not clear retry attributes' do
              model_record.verification_pending!

              expect(model_record.reload).to have_attributes(
                verification_state: DummyVerifiableModel.verification_state_value(:verification_pending),
                verification_retry_count: 1,
                verification_retry_at: be_present
              )
            end

            it 'logs the verification state transition' do
              expect(Gitlab::Geo::Logger).to receive(:debug).with(
                hash_including(
                  message: 'Verification state transition',
                  class: DummyVerifiableModelState.name,
                  id: model_record.id,
                  from: 'verification_failed',
                  to: 'verification_pending',
                  result: true
                )
              )

              model_record.verification_pending!
            end
          end
        end

        context 'with a stale in-memory verification_failure' do
          before do
            # A nil count would make the reset to zero dirty and hide a stale-copy failure.
            model_record.update!(verification_retry_count: 0, verification_retry_at: nil)
          end

          it 'lets the stale writer lose when a stale pending copy races a concurrent failure', :aggregate_failures do
            stale = load_worker_copy(model_record)

            model_record.verification_failed_with_message!('foo')

            stale.verification_pending!

            expect(stale.reload).to be_verification_failed
            expect(stale.verification_failure).to eq('foo')
            expect(stale.verification_retry_count).to eq(1)
            expect(stale.verification_retry_at).to be_present
            expect(stale).to be_valid
          end

          it 'issues no UPDATE on a clean pending-to-pending transition' do
            stale = load_worker_copy(model_record)

            recorder = ActiveRecord::QueryRecorder.new { stale.verification_pending! }

            expect(recorder.log.select { |query| query.include?('UPDATE') }).to be_empty
          end

          it 'clears a concurrently-written message when moving from disabled to pending', :aggregate_failures do
            model_record.verification_disabled!
            stale = load_worker_copy(model_record)

            model_record.verification_started!
            model_record.verification_failed_with_message!('foo')

            stale.verification_pending!

            expect(stale.reload).to be_verification_pending
            expect(stale.verification_failure).to be_nil
            expect(stale.verification_retry_count).to eq(1)
            expect(stale.verification_retry_at).to be_present
          end

          it 'clears a concurrently-written message when moving from started to pending', :aggregate_failures do
            model_record.verification_started!
            stale = load_worker_copy(model_record)

            load_worker_copy(model_record).verification_failed_with_message!('foo')

            stale.verification_pending!

            expect(stale.reload).to be_verification_pending
            expect(stale.verification_failure).to be_nil
            expect(stale.verification_retry_count).to eq(0)
            expect(stale.verification_retry_at).to be_nil
          end

          it 'clears concurrent failure fields when moving from succeeded to pending', :aggregate_failures do
            model_record.verification_started!
            model_record.verification_succeeded_with_checksum!('abc', Time.current)
            stale = load_worker_copy(model_record)

            model_record.verification_failed_with_message!('foo')

            stale.verification_pending!

            expect(stale.reload).to be_verification_pending
            expect(stale.verification_failure).to be_nil
            expect(stale.verification_retry_count).to eq(0)
            expect(stale.verification_retry_at).to be_nil
          end

          it 'clears a concurrently-written message when moving from started to succeeded', :aggregate_failures do
            model_record.verification_started!
            stale = load_worker_copy(model_record)
            stale.verification_checksum = 'abc'

            load_worker_copy(model_record).verification_failed_with_message!('foo')

            stale.verification_succeeded!

            expect(stale.reload).to be_verification_succeeded
            expect(stale.verification_failure).to be_nil
            expect(stale.verification_retry_count).to eq(0)
            expect(stale.verification_retry_at).to be_nil
          end
        end

        it 'logs verification state transitions' do
          [
            [:debug, 'verification_pending', 'verification_started', -> { model_record.verification_started }],
            [:debug, 'verification_started', 'verification_succeeded',
              -> { model_record.verification_succeeded_with_checksum!('123', Time.current) }],
            [:debug, 'verification_succeeded', 'verification_started', -> { model_record.verification_started }],
            [:warn, 'verification_started', 'verification_failed',
              -> { model_record.verification_failed_with_message!('foo') }],
            [:info, 'verification_failed', 'verification_disabled', -> { model_record.verification_disabled }]
          ].each do |level, from, to, transition|
            expect(Gitlab::Geo::Logger).to receive(level).with(
              hash_including(
                message: 'Verification state transition',
                class: DummyVerifiableModelState.name,
                id: model_record.id,
                from: from,
                to: to,
                result: true
              )
            )

            transition.call
          end
        end
      end

      describe '.verification_state_value' do
        it 'returns the integer for a symbol or string key', :aggregate_failures do
          expect(DummyVerifiableModel.verification_state_value(:verification_failed)).to eq(3)
          expect(DummyVerifiableModel.verification_state_value('verification_failed')).to eq(3)
        end

        it 'raises for an unknown key' do
          expect { DummyVerifiableModel.verification_state_value(:verification_bogus) }
            .to raise_error(KeyError, 'key not found: "verification_bogus"')
        end

        it 'raises for nil' do
          expect { DummyVerifiableModel.verification_state_value(nil) }
            .to raise_error(KeyError, 'key not found: nil')
        end
      end

      describe '.verification_pending_batch' do
        let(:pending_value) { DummyVerifiableModel.verification_state_value(:verification_pending) }

        # 2 records for a total of 3 with model_record
        let!(:other_pending_ids) do
          [7.days.ago, 6.days.ago].map { |verified_at| create_with_state(verification_state: pending_value, verified_at: verified_at).id }
        end

        before do
          model_record.save!
        end

        it 'returns IDs of rows pending verification' do
          expect(model_record.class.verification_pending_batch(batch_size: 3)).to include(model_record.id)
        end

        it 'marks verification as started' do
          model_record.class.verification_pending_batch(batch_size: 3)

          expect(model_record.reload.verification_started?).to be_truthy
          expect(model_record.verification_started_at).to be_present
        end

        it 'limits with batch_size and orders records by verified_at with NULLs first' do
          expected = [model_record.id, other_pending_ids.first]

          # `match_array` instead of `eq` because the UPDATE query does not
          # guarantee that results are returned in the same order as the subquery
          # used to SELECT the correct batch.
          expect(model_record.class.verification_pending_batch(batch_size: 2)).to match_array(expected)
        end

        context 'other verification states' do
          it 'does not include them' do
            model_record.verification_started!

            expect(model_record.class.verification_pending_batch(batch_size: 3)).not_to include(model_record.id)

            model_record.verification_succeeded_with_checksum!('foo', Time.current)

            expect(model_record.class.verification_pending_batch(batch_size: 3)).not_to include(model_record.id)

            model_record.verification_started
            model_record.verification_failed_with_message!('foo')

            expect(model_record.class.verification_pending_batch(batch_size: 3)).not_to include(model_record.id)
          end
        end

        it 'logs the verification state transition' do
          expect(Gitlab::Geo::Logger).to receive(:debug).with(hash_including(
            message: 'Batch verification state transition',
            table: model_record.class.verification_state_table_name,
            "#{model_record.class.verification_state_model_key}": match(/\d+,\d+,\d+/),
            count: 3,
            from: 'verification_pending',
            to: 'verification_started',
            method: 'verification_pending_batch'
          ))

          model_record.class.verification_pending_batch(batch_size: 4)
        end
      end

      describe '.verification_failed_batch' do
        let(:failed_value) { DummyVerifiableModel.verification_state_value(:verification_failed) }

        # 2 records for a total of 3 with model_record
        let!(:other_failed_ids) do
          [7.days.ago, 6.days.ago].map do |retry_at|
            create_with_state(verification_state: failed_value, verification_failure: 'error', verification_retry_at: retry_at).id
          end
        end

        before do
          model_record.save!
          model_record.verification_started
          model_record.verification_failed_with_message!('foo')
        end

        context 'with a failed record with retry due' do
          before do
            model_record.update!(verification_retry_at: 1.minute.ago)
          end

          it 'returns IDs of rows pending verification' do
            expect(model_record.class.verification_failed_batch(batch_size: 3)).to include(model_record.id)
          end

          it 'marks verification as started' do
            model_record.class.verification_failed_batch(batch_size: 3)

            expect(model_record.reload.verification_started?).to be_truthy
            expect(model_record.verification_started_at).to be_present
          end

          it 'limits with batch_size and orders records by verification_retry_at with NULLs first' do
            # `match_array` instead of `eq` because the UPDATE query does not
            # guarantee that results are returned in the same order as the subquery
            # used to SELECT the correct batch.
            expect(model_record.class.verification_failed_batch(batch_size: 2)).to match_array(other_failed_ids)
          end

          context 'other verification states' do
            it 'does not include them' do
              model_record.verification_started!

              expect(model_record.class.verification_failed_batch(batch_size: 5)).not_to include(model_record.id)

              model_record.verification_succeeded_with_checksum!('foo', Time.current)

              expect(model_record.class.verification_failed_batch(batch_size: 5)).not_to include(model_record.id)

              model_record.verification_pending!

              expect(model_record.class.verification_failed_batch(batch_size: 5)).not_to include(model_record.id)
            end
          end

          it 'logs the verification state transition' do
            expect(Gitlab::Geo::Logger).to receive(:debug).with(hash_including(
              message: 'Batch verification state transition',
              table: model_record.class.verification_state_table_name,
              "#{model_record.class.verification_state_model_key}": match(/\d+,\d+,\d+/),
              count: 3,
              from: 'verification_failed',
              to: 'verification_started',
              method: 'verification_failed_batch'
            ))

            model_record.class.verification_failed_batch(batch_size: 4)
          end
        end

        context 'when verification_retry_at is in the future' do
          it 'does not return the row' do
            model_record.update!(verification_retry_at: 1.minute.from_now)

            expect(model_record.class.verification_failed_batch(batch_size: 3)).not_to include(model_record.id)
          end
        end
      end

      describe '.reverify_batch' do
        let(:succeeded_value) { DummyVerifiableModel.verification_state_value(:verification_succeeded) }

        before do
          [3.days.ago, 4.days.ago].each do |verified_at|
            create_with_state(verification_state: succeeded_value, verification_checksum: 'abc', verified_at: verified_at)
          end

          model_record.save!
          model_record.verification_started
          model_record.verification_succeeded_with_checksum!('foo', Time.current)

          model_record.update!(verified_at: 15.days.ago)
        end

        it 'sets pending status to records with outdated verification' do
          expect do
            expect(model_record.class.reverify_batch(batch_size: 100)).to eq 1
          end.to change { model_record.reload.verification_pending? }.to be_truthy
        end

        it 'limits the update with batch_size' do
          DummyVerifiableModelState.update_all(verified_at: 15.days.ago)

          expect(model_record.class.reverify_batch(batch_size: 2)).to eq 2
          expect(DummyVerifiableModel.verification_pending.count).to eq 2
        end
      end

      describe '.fail_verification_timeouts' do
        before do
          model_record.save!
          model_record.verification_started!
        end

        context 'when verification has not timed out for a record' do
          it 'does not update verification state' do
            model_record.update!(verification_started_at: (described_class::VERIFICATION_TIMEOUT - 1.minute).ago)

            DummyVerifiableModel.fail_verification_timeouts

            expect(model_record.reload.verification_started?).to be_truthy
          end
        end

        context 'when verification has timed out for a record' do
          before do
            model_record.update!(verification_started_at: (described_class::VERIFICATION_TIMEOUT + 1.minute).ago)
          end

          it 'sets verification state to failed' do
            DummyVerifiableModel.fail_verification_timeouts

            expect(model_record.reload.verification_failed?).to be_truthy
            expect(model_record.verification_failure).to eq("Verification timed out after #{described_class::VERIFICATION_TIMEOUT}")
          end

          it 'logs the verification state transition' do
            expect(Gitlab::Geo::Logger).to receive(:warn).with(
              hash_including(
                message: 'Verification state transition',
                class: DummyVerifiableModel.verification_state_table_class.name,
                id: model_record.id,
                from: 'verification_started',
                to: 'verification_failed',
                result: true
              )
            )

            DummyVerifiableModel.fail_verification_timeouts
          end
        end
      end

      describe '#track_checksum_attempt!', :aggregate_failures do
        before do
          model_record.save!
        end

        context 'when verification was not yet started' do
          it 'starts verification' do
            expect do
              model_record.track_checksum_attempt! do
                'a_checksum_value'
              end
            end.to change { model_record.verification_started_at }.from(nil)
          end

          it 'sets verification_succeeded' do
            expect do
              model_record.track_checksum_attempt! do
                'a_checksum_value'
              end
            end.to change { model_record.verification_succeeded? }.from(false).to(true)
          end
        end

        context 'when verification was started' do
          it 'does not update verification_started_at' do
            model_record.verification_started!
            expected = model_record.verification_started_at

            model_record.track_checksum_attempt! do
              'a_checksum_value'
            end

            expect(model_record.verification_started_at).to be_within(1.second).of(expected)
          end
        end

        it 'yields to the checksum calculation' do
          expect do |probe|
            model_record.track_checksum_attempt!(&probe)
          end.to yield_with_no_args
        end

        context 'when an error occurs while yielding' do
          context 'when the record was failed' do
            it 'sets verification_failed and increments verification_retry_count' do
              model_record.verification_failed_with_message!('foo')

              model_record.track_checksum_attempt! do
                raise 'an error'
              end

              expect(model_record.reload.verification_failed?).to be_truthy
              expect(model_record.verification_retry_count).to eq(2)
            end
          end
        end

        context 'when the yielded block returns nil' do
          context 'when the record was pending' do
            it 'sets verification_failed and sets verification_retry_count to 1' do
              model_record.track_checksum_attempt! { nil }

              expect(model_record.reload.verification_failed?).to be_truthy
              expect(model_record.verification_retry_count).to eq(1)
            end
          end

          context 'when the record was failed' do
            it 'sets verification_failed and increments verification_retry_count' do
              model_record.verification_failed_with_message!('foo')

              model_record.track_checksum_attempt! { nil }

              expect(model_record.reload.verification_failed?).to be_truthy
              expect(model_record.verification_retry_count).to eq(2)
            end
          end
        end
      end

      describe '#verification_succeeded_with_checksum!' do
        before do
          model_record.save!
          model_record.verification_started!
        end

        context 'when the resource was updated during checksum calculation' do
          let(:calculation_started_at) { model_record.verification_started_at - 1.second }

          it 'sets state to pending' do
            model_record.verification_succeeded_with_checksum!('abc123', calculation_started_at)

            expect(model_record.reload.verification_pending?).to be_truthy
          end
        end

        context 'when the resource was not updated during checksum calculation' do
          let(:calculation_started_at) { model_record.verification_started_at + 1.second }

          it 'saves the checksum' do
            model_record.verification_succeeded_with_checksum!('abc123', calculation_started_at)

            expect(model_record.reload.verification_succeeded?).to be_truthy
            expect(model_record.reload.verification_checksum).to eq('abc123')
            expect(model_record.verified_at).not_to be_nil
          end
        end

        context 'primary node' do
          it 'calls replicator.geo_handle_after_checksum_succeeded' do
            stub_current_geo_node(primary_node)

            expect(model_record.replicator).to receive(:geo_handle_after_checksum_succeeded)

            model_record.verification_succeeded_with_checksum!('abc123', Time.current)
          end
        end

        context 'secondary node' do
          it 'does not call replicator.geo_handle_after_checksum_succeeded' do
            stub_current_geo_node(secondary_node)

            expect(model_record.replicator).not_to receive(:geo_handle_after_checksum_succeeded)

            model_record.verification_succeeded_with_checksum!('abc123', Time.current)
          end
        end
      end

      describe '#verification_failed_with_message!', :aggregate_failures do
        before do
          model_record.save!
        end

        it 'saves the error message and increments retry counter' do
          error = double('error', message: 'An error message')

          model_record.verification_started!
          model_record.verification_failed_with_message!('Failure to calculate checksum', error)

          expect(model_record.reload.verification_failed?).to be_truthy
          expect(model_record.reload.verification_failure).to eq 'Failure to calculate checksum: An error message'
          expect(model_record.verification_retry_count).to be 1
          expect(model_record.verification_checksum).to be_nil
        end

        it 'does not raise an error when failure message is too long' do
          error = double('error', message: 'An error message')
          failure = 'Failure to calculate checksum is too long' * 10

          model_record.verification_started!

          expect { model_record.verification_failed_with_message!(failure, error) }.not_to raise_error

          expect(model_record.reload.verification_failed?).to be_truthy
          expect(model_record.reload.verification_failure.length).to be 255
          expect(model_record.verification_retry_count).to be 1
          expect(model_record.verification_checksum).to be_nil
        end

        it 'persists the message even when it matches the stale in-memory value' do
          model_record.verification_started!
          model_record.verification_failed_with_message!('foo')

          stale = load_worker_copy(model_record)
          model_record.verification_pending!
          stale.verification_started

          stale.verification_failed_with_message!('foo')

          expect(model_record.reload).to be_verification_failed
          expect(model_record.verification_failure).to eq 'foo'
        end

        it 'logs errors in geo.log' do
          original_error = StandardError.new('foo')
          allow(model_record).to receive(:verification_failed!).and_raise(StandardError, 'bar')
          model_record.verification_started!

          expect(Gitlab::Geo::Logger).to receive(:error).with(hash_including(
            message: 'Error during verification',
            error: 'foo',
            id: model_record.id
          ))
          expect(Gitlab::Geo::Logger).to receive(:error).with(hash_including(
            message: 'Error when saving failed verification',
            error: 'bar',
            id: model_record.id
          ))
          expect do
            model_record.verification_failed_with_message!('Error during verification', original_error)
          end.to raise_error(StandardError, 'bar')
        end
      end

      describe '#verification_started!' do
        it 'flips the state to started state without reseting/reloading the original object (only state record)' do
          model_record.verification_failure = 'draft changes'

          expect { model_record.verification_started! }.to change { model_record.verification_state }.from(0).to(1)
          expect(model_record.verification_failure).to eq('draft changes')
        end
      end

      describe '.needs_verification' do
        it 'includes verification_pending' do
          model_record.save!

          expect(model_record.class.needs_verification).to include(model_record)
        end

        it 'includes verification_failed and verification_retry_due' do
          model_record.verification_started
          model_record.verification_failed_with_message!('foo')
          model_record.update!(verification_retry_at: 1.minute.ago)

          expect(model_record.class.needs_verification).to include(model_record)
        end

        it 'excludes verification_failed with future verification_retry_at' do
          model_record.verification_started
          model_record.verification_failed_with_message!('foo')
          model_record.update!(verification_retry_at: 1.minute.from_now)

          expect(model_record.class.needs_verification).not_to include(model_record)
        end
      end

      describe '.needs_reverification' do
        let(:pending_value) { DummyVerifiableModel.verification_state_value(:verification_pending) }
        let(:failed_value) { DummyVerifiableModel.verification_state_value(:verification_failed) }
        let(:succeeded_value) { DummyVerifiableModel.verification_state_value(:verification_succeeded) }

        it 'includes verification_succeeded with expired checksum' do
          model_record.verification_state_object.update!(verification_state: succeeded_value,
            verified_at: 15.days.ago,
            verification_checksum: 'abc')

          expect(model_record.class.needs_reverification.first).to eq(model_record)
        end

        it 'excludes non-success verification states and fresh checksums' do
          [pending_value, failed_value, succeeded_value].each_with_index do |state, i|
            state_params = { verification_state: state, verified_at: (i * 3).days.ago }
            state_params = state_params.merge(verification_checksum: 'abc') if state == succeeded_value
            state_params = state_params.merge(verification_failure: 'error') if state == failed_value

            DummyVerifiableModel.new.update!(state_params)
          end

          expect(model_record.class.needs_reverification.count).to eq 0
        end
      end

      describe '.reverification_batch_relation' do
        let(:succeeded_value) { DummyVerifiableModel.verification_state_value(:verification_succeeded) }

        def create_succeeded(verified_at:)
          create_with_state(verification_state: succeeded_value, verified_at: verified_at, verification_checksum: 'abc')
        end

        it 'returns the records verified longest ago first' do
          newer = create_succeeded(verified_at: 15.days.ago)
          oldest = create_succeeded(verified_at: 30.days.ago)
          older = create_succeeded(verified_at: 20.days.ago)
          create_succeeded(verified_at: 1.day.ago)

          expect(DummyVerifiableModel.reverification_batch_relation(batch_size: 10))
            .to eq([oldest, older, newer])
        end
      end

      context 'with verification not pending / not disabled' do
        let(:pending) { DummyVerifiableModel.new }
        let(:started) { DummyVerifiableModel.new }
        let(:succeeded) { DummyVerifiableModel.new }
        let(:failed) { DummyVerifiableModel.new }
        let(:disabled) { DummyVerifiableModel.new }

        before do
          pending.update!(verification_state: DummyVerifiableModel.verification_state_value(:verification_pending))
          started.update!(verification_state: DummyVerifiableModel.verification_state_value(:verification_started))
          succeeded.update!(verification_state: DummyVerifiableModel.verification_state_value(:verification_succeeded), verification_checksum: 'abc')
          failed.update!(verification_state: DummyVerifiableModel.verification_state_value(:verification_failed), verification_failure: 'error')
          disabled.update!(verification_state: DummyVerifiableModel.verification_state_value(:verification_disabled))
        end

        describe '.verification_not_disabled' do
          it 'returns available verifiables, excluding verification_disabled' do
            expect(model_record.class.verification_not_disabled).to match_array([pending, started, succeeded, failed])
          end
        end

        describe '.verification_not_pending' do
          it 'returns available verifiables, excluding verification_pending' do
            expect(model_record.class.verification_not_pending).to match_array([started, succeeded, failed, disabled])
          end
        end
      end
    end
  end

  context 'for registry classes' do
    before do
      stub_current_geo_node(secondary_node)
    end

    shared_context 'with Geo registries' do
      let_it_be(:factory, freeze: true) { :geo_package_file_registry }
      let_it_be(:registry_class) { Geo::PackageFileRegistry }

      let_it_be(:pending_value, freeze: true) { registry_class.verification_state_value(:verification_pending) }
      let_it_be(:failed_value, freeze: true) { registry_class.verification_state_value(:verification_failed) }
      let_it_be(:succeeded_value, freeze: true) { registry_class.verification_state_value(:verification_succeeded) }

      let_it_be(:pending, freeze: true) { create(factory, :synced, verification_state: pending_value) }
      let_it_be(:started, freeze: true) { create(factory, :synced, verification_state: registry_class.verification_state_value(:verification_started)) }

      let_it_be(:succeeded, freeze: true) do
        create(factory, :synced, verification_state: succeeded_value, verification_checksum: 'abc123')
      end

      let_it_be(:failed, freeze: true) do
        create(factory, :synced, verification_state: failed_value, verification_failure: 'Foo bar')
      end
    end

    describe '.fail_verification_timeouts' do
      it 'sets sync state to failed' do
        registry = create(:geo_package_file_registry, :synced, verification_started_at: (described_class::VERIFICATION_TIMEOUT + 1.minute).ago, verification_state: 1)

        registry.class.fail_verification_timeouts

        expect(registry.reload.failed?).to be_truthy
        expect(registry.last_sync_failure).to match(/Verification timed out/)
        expect(registry.retry_count).to eq(1)
        expect(registry.verification_failed?).to be_truthy
        expect(registry.verification_failure).to match(/Verification timed out/)
      end
    end

    describe '.verification_not_disabled' do
      include_context 'with Geo registries'

      it 'returns available verifiables, excluding verification_disabled' do
        # disabled will not be returned
        create(factory, :synced, verification_state: registry_class.verification_state_value(:verification_disabled))

        expect(registry_class.verification_not_disabled).to match_array([pending, started, succeeded, failed])
      end
    end

    describe '.verification_not_pending' do
      include_context 'with Geo registries'

      it 'returns available verifiables, excluding verification_pending' do
        expect(registry_class.verification_not_pending).to match_array([started, succeeded, failed])
      end
    end

    describe '#verification_started!' do
      it 'flips the state to started state' do
        registry = create(:geo_package_file_registry)

        expect { registry.verification_started! }.to change { registry.verification_state }.from(0).to(1)
      end
    end

    describe '.needs_verification' do
      include_context 'with Geo registries'

      let_it_be(:failed_retry_due, freeze: true) do
        create(factory, :synced, verification_state: failed_value, verification_failure: 'Foo bar', verification_retry_at: 1.minute.ago)
      end

      let_it_be(:failed_future_retry_due, freeze: true) do
        create(factory, :synced, verification_state: failed_value, verification_failure: 'Foo bar', verification_retry_at: 1.minute.from_now)
      end

      it 'only includes verification_pending, failed and retry_due in the past' do
        records = registry_class.needs_verification

        expect(records.pluck(:id)).to match_array([pending.id, failed_retry_due.id, failed.id])
        expect(records.size).to eq(3)
      end
    end

    describe '.needs_reverification' do
      include_context 'with Geo registries'

      let_it_be(:outdated_success, freeze: true) do
        create(factory, :synced, verification_state: succeeded_value, verification_checksum: 'abc123', verified_at: 4.months.ago)
      end

      it 'includes verification_succeeded with expired checksum' do
        results = registry_class.needs_reverification

        expect(results.first).to eq(outdated_success)
        expect(results.size).to eq(1)
      end

      it 'excludes non-success verification states and fresh checksums' do
        [pending_value, failed_value, succeeded_value].each_with_index do |state, i|
          state_params = { verification_state: state, verified_at: (i * 3).days.ago }
          state_params = state_params.merge(verification_checksum: 'abc') if state == succeeded_value
          state_params = state_params.merge(verification_failure: 'error') if state == failed_value

          create(factory, :synced, **state_params)
        end

        results = registry_class.needs_reverification

        # There still should be only the one result
        expect(results.first).to eq(outdated_success)
        expect(results.size).to eq(1)
      end
    end
  end
end
