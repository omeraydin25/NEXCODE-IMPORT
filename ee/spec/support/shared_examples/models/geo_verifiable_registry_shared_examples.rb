# frozen_string_literal: true

RSpec.shared_examples 'a Geo verifiable registry' do
  include EE::GeoHelpers

  subject(:registry_record) { create_registry_without_model_record(:synced) }

  context 'state machine' do
    context 'when transitioning to synced' do
      let(:registry) { create_registry_without_model_record(:started) }

      it 'marks verification as pending' do
        allow(registry).to receive(:ready_to_verify?).and_return(true)

        registry.synced!

        expect(registry.reload).to be_verification_pending
      end

      context 'when the model_record cannot be verified' do
        before do
          allow(registry).to receive(:ready_to_verify?).and_return(false)
        end

        context 'when the registry is already verification_disabled' do
          let(:registry) { create_registry_without_model_record(:started, verification_state: verification_state_value(:verification_disabled)) }

          it 'changes verification to disabled' do
            registry.synced!

            expect(registry.reload).to be_verification_disabled
          end
        end

        context 'when the registry is verification_pending' do
          let(:registry) { create_registry_without_model_record(:started) }

          it 'changes verification to disabled' do
            registry.synced!

            expect(registry.reload).to be_verification_disabled
          end
        end
      end
    end

    context 'when transitioning to pending' do
      context 'when synced' do
        let(:registry) { create_registry_without_model_record(:synced) }

        it 'marks verification as disabled' do
          registry.pending!

          expect(registry.reload).to be_verification_disabled
        end
      end

      context 'when failed' do
        let(:registry) { create_registry_without_model_record(:failed) }

        it 'marks verification as disabled' do
          registry.pending!

          expect(registry.reload).to be_verification_disabled
        end
      end
    end

    context 'when transitioning to started' do
      context 'when brand-new pending' do
        let(:registry) { create_registry_without_model_record }

        it 'keeps verification pending so the skip-download optimization still applies', :aggregate_failures do
          registry.start!

          expect(registry.reload).to be_verification_pending
          expect(registry.brand_new_pending?).to be_truthy
        end
      end

      context 'when synced' do
        let(:registry) { create_registry_without_model_record(:synced) }

        it 'marks verification as disabled' do
          registry.start!

          expect(registry.reload).to be_verification_disabled
        end
      end

      context 'when failed' do
        let(:registry) { create_registry_without_model_record(:failed) }

        it 'marks verification as disabled' do
          registry.start!

          expect(registry.reload).to be_verification_disabled
        end
      end

      context 'when verification_failed with a blank verification_failure' do
        # Regression test for https://gitlab.com/gitlab-org/gitlab/-/issues/562921
        let(:registry) do
          create_registry_without_model_record(:failed,
            verification_state: verification_state_value(:verification_failed),
            verification_failure: 'temp')
        end

        before do
          # Reproduce the invalid data state the way these rows exist in
          # production: verification_failed with a NULL verification_failure.
          # update_column bypasses the presence validation.
          registry.update_column(:verification_failure, nil)
        end

        it 'does not raise and disables verification', :aggregate_failures do
          expect { registry.start! }.not_to raise_error
          expect(registry.reload).to be_verification_disabled
        end
      end
    end

    context 'when a verification failure triggers a resync' do
      # A verification failure calls `failed` (see #before_verification_failed),
      # and the resync's `:start` transition disables verification. The
      # verification failure fields must survive that round trip, otherwise
      # `verification_retry_count` resets on every resync and can never exceed 1.
      let(:registry) { create_registry_without_model_record(:synced) }

      before do
        allow(registry).to receive(:ready_to_verify?).and_return(true)
      end

      it 'accumulates verification_retry_count across resyncs', :aggregate_failures do
        3.times do |attempt|
          registry.verification_failed_with_message!('Checksum does not match the primary checksum')

          expect(registry.reload.verification_retry_count).to eq(attempt + 1)

          # The resync scheduled by the verification failure. The data is fine,
          # so it succeeds.
          registry.start!
          registry.synced!

          expect(registry.reload).to be_verification_pending
          expect(registry.verification_retry_count).to eq(attempt + 1)
        end
      end

      it 'clears verification_retry_count once verification succeeds' do
        registry.verification_failed_with_message!('Checksum does not match the primary checksum')
        registry.start!
        registry.synced!

        registry.verification_started!
        registry.verification_succeeded_with_checksum!('abc123', Time.current)

        expect(registry.reload.verification_retry_count).to eq(0)
      end
    end
  end

  context 'verification_state machine' do
    context 'when transitioning to verification_failed', :aggregate_failures do
      it 'changes state from synced to failed' do
        registry = create_registry_without_model_record(:synced)

        registry.verification_failed_with_message!('foo')

        expect(registry.reload).to be_failed
        expect(registry.verification_failure).to eq('foo')
        expect(registry.last_sync_failure).to eq('Verification failed with: foo')
        expect(registry.retry_count).to eq(1)
      end

      it 'persists verification_failure when a concurrent writer cleared it after the row was loaded' do
        registry = create_registry_without_model_record(:verification_failed)
        message = registry.verification_failure

        described_class.send(:start_verification_batch, described_class.where(id: registry.id))
        stale = described_class.find(registry.id)
        described_class.find(registry.id).verification_pending!

        stale.verification_failed_with_message!(message)

        expect(registry.reload).to be_verification_failed
        expect(registry.verification_failure).to eq(message)
      end

      it 'lets the stale writer lose when a stale pending copy races a concurrent mismatch', :aggregate_failures do
        registry = create_registry_without_model_record(:synced, verification_retry_count: 0, verification_retry_at: nil)
        registry.verification_pending!
        stale = described_class.find(registry.id)

        registry.verification_failed_due_to_mismatch!('abc123', 'def456')

        stale.verification_pending!

        expect(stale.reload).to be_verification_failed
        expect(stale.verification_failure).to be_present
        expect(stale.checksum_mismatch).to be(true)
        expect(stale.verification_checksum_mismatched).to be_present
        expect(stale.verification_retry_count).to eq(1)
        expect(stale.verification_retry_at).to be_present
        expect(stale).to be_valid
      end

      %i[verification_started verification_succeeded].each do |state|
        it "clears concurrent failure fields when a stale copy moves from #{state} to pending", :aggregate_failures do
          registry = create_registry_without_model_record(:synced,
            verification_state: described_class.verification_state_value(state),
            verification_checksum: 'abc123', verification_retry_count: 0, verification_retry_at: nil)
          stale = described_class.find(registry.id)

          registry.verification_failed_due_to_mismatch!('abc123', 'def456')

          stale.verification_pending!

          expect(stale.reload).to be_verification_pending
          expect(stale.verification_failure).to be_nil
          expect(stale.checksum_mismatch).to be(false)
          expect(stale.verification_checksum_mismatched).to be_nil
          expect(stale.verification_retry_count).to eq(0)
          expect(stale.verification_retry_at).to be_nil
        end
      end

      it 'clears a concurrently-written message when a stale copy moves from disabled to pending', :aggregate_failures do
        registry = create_registry_without_model_record(:synced)
        registry.verification_disabled!
        stale = described_class.find(registry.id)

        described_class.find(registry.id).verification_failed_with_message!('foo')

        stale.verification_pending!

        expect(stale.reload).to be_verification_pending
        expect(stale.verification_failure).to be_nil
        expect(stale.verification_retry_count).to eq(1)
        expect(stale.verification_retry_at).to be_present
      end

      it 'clears a concurrently-written message when a stale copy moves to succeeded', :aggregate_failures do
        registry = create_registry_without_model_record(:synced, verification_retry_count: 0, verification_retry_at: nil)
        registry.verification_started!
        stale = described_class.find(registry.id)
        stale.verification_checksum = 'abc123'

        described_class.find(registry.id).verification_failed_with_message!('foo')

        stale.verification_succeeded!

        expect(stale.reload).to be_verification_succeeded
        expect(stale.verification_failure).to be_nil
        expect(stale.verification_retry_count).to eq(0)
        expect(stale.verification_retry_at).to be_nil
      end

      it 'clears a concurrently-recorded checksum mismatch when a stale copy moves to succeeded', :aggregate_failures do
        registry = create_registry_without_model_record(:synced, verification_retry_count: 0, verification_retry_at: nil)
        registry.verification_started!
        stale = described_class.find(registry.id)
        stale.verification_checksum = 'abc123'

        described_class.find(registry.id).verification_failed_due_to_mismatch!('ab' * 32, 'cd' * 32)

        stale.verification_succeeded!

        expect(stale.reload).to be_verification_succeeded
        expect(stale.checksum_mismatch).to be(false)
        expect(stale.verification_checksum_mismatched).to be_nil
        expect(stale.verification_retry_count).to eq(0)
        expect(stale.verification_retry_at).to be_nil
      end
    end
  end

  describe '.verification_pending_batch' do
    before do
      subject.save!
    end

    it 'returns IDs of rows which are synced and pending verification' do
      expect(described_class.verification_pending_batch(batch_size: 4)).to match_array([subject.model_record_id])
    end

    it 'excludes rows which are not synced or are not pending verification' do
      create_registry_without_model_record(verification_state: verification_state_value(:verification_pending))
      create_registry_without_model_record(:started, verification_state: verification_state_value(:verification_pending))
      create_registry_without_model_record(:failed, verification_state: verification_state_value(:verification_pending))
      create_registry_without_model_record(:synced, verification_state: verification_state_value(:verification_failed), verification_failure: 'foo')
      create_registry_without_model_record(:synced, verification_state: verification_state_value(:verification_started))
      create_registry_without_model_record(:synced, verification_state: verification_state_value(:verification_succeeded), verification_checksum: 'abc123')
      create_registry_without_model_record(:synced, verification_state: verification_state_value(:verification_disabled))
      expect(described_class.verification_pending_batch(batch_size: 4)).to match_array([subject.model_record_id])
    end

    it 'marks verification as started' do
      described_class.verification_pending_batch(batch_size: 4)

      expect(subject.reload.verification_started?).to be_truthy
      expect(subject.verification_started_at).to be_present
    end

    it 'logs the verification state transition' do
      create_registry_without_model_record(:synced, verification_state: verification_state_value(:verification_pending))

      expect(Gitlab::Geo::Logger).to receive(:debug).with(hash_including(
        message: 'Batch verification state transition',
        table: described_class.table_name,
        "#{described_class.verification_state_model_key}": match(/\d+,\d+/),
        count: 2,
        from: 'verification_pending',
        to: 'verification_started',
        method: 'verification_pending_batch'
      ))

      described_class.verification_pending_batch(batch_size: 4)
    end
  end

  describe '.verification_failed_batch' do
    before do
      # The setup is unusual because we don't want
      # `before_verification_failure` to set the sync state to `:failed`.
      # This lets us test things that are synced but failed verification, which
      # should not happen anymore, but may exist from before we implemented
      # automatic resync of verification failures.
      subject.synced!
      subject.verification_state = verification_state_value(:verification_failed)
      subject.verification_failure = 'foo'
      subject.verification_retry_count = 1
      subject.verified_at = Time.current
      subject.verification_retry_at = verification_retry_at
      subject.save!
    end

    context 'with a failed record with retry due' do
      let(:verification_retry_at) { 1.minute.ago }

      it 'returns IDs of rows which are synced and have failed verification' do
        expect(described_class.verification_failed_batch(batch_size: 4)).to match_array([subject.model_record_id])
      end

      it 'excludes rows which are not synced or have not failed verification' do
        create_registry_without_model_record(verification_state: verification_state_value(:verification_failed), verification_failure: 'foo')
        create_registry_without_model_record(:started, verification_state: verification_state_value(:verification_failed), verification_failure: 'foo')
        create_registry_without_model_record(:failed, verification_state: verification_state_value(:verification_failed), verification_failure: 'foo')
        create_registry_without_model_record(:synced, verification_state: verification_state_value(:verification_pending))
        create_registry_without_model_record(:synced, verification_state: verification_state_value(:verification_started))
        create_registry_without_model_record(:synced, verification_state: verification_state_value(:verification_succeeded), verification_checksum: 'abc123')
        create_registry_without_model_record(:synced, verification_state: verification_state_value(:verification_disabled))
        expect(described_class.verification_failed_batch(batch_size: 4)).to match_array([subject.model_record_id])
      end

      it 'marks verification as started' do
        described_class.verification_failed_batch(batch_size: 4)

        expect(subject.reload.verification_started?).to be_truthy
        expect(subject.verification_started_at).to be_present
      end

      it 'logs the verification state transition' do
        expect(Gitlab::Geo::Logger).to receive(:debug).with(hash_including(
          message: 'Batch verification state transition',
          table: described_class.table_name,
          "#{described_class.verification_state_model_key}": match(/\d+/),
          count: 1,
          from: 'verification_failed',
          to: 'verification_started',
          method: 'verification_failed_batch'
        ))

        described_class.verification_failed_batch(batch_size: 4)
      end
    end

    context 'when verification_retry_at is in the future' do
      let(:verification_retry_at) { 1.minute.from_now }

      it 'does not return the row which failed verification' do
        expect(subject.class.verification_failed_batch(batch_size: 4)).not_to include(subject.model_record_id)
      end
    end
  end

  describe '.needs_verification_count' do
    before do
      subject.save!
    end

    it 'returns the number of rows which are synced and pending verification' do
      expect(described_class.needs_verification_count(limit: 3)).to eq(1)
    end

    it 'includes rows which are synced and failed verification and are due for retry' do
      create_registry_without_model_record(:synced, verification_state: verification_state_value(:verification_failed), verification_failure: 'foo', verification_retry_at: 1.minute.ago)

      expect(described_class.needs_verification_count(limit: 3)).to eq(2)
    end

    it 'excludes rows which are synced and failed verification and have a future retry time' do
      create_registry_without_model_record(:synced, verification_state: verification_state_value(:verification_failed), verification_failure: 'foo', verification_retry_at: 1.minute.from_now)

      expect(described_class.needs_verification_count(limit: 3)).to eq(1)
    end

    it 'excludes rows which are not synced or are not (pending or failed) verification' do
      create_registry_without_model_record(verification_state: verification_state_value(:verification_pending))
      create_registry_without_model_record(:started, verification_state: verification_state_value(:verification_pending))
      create_registry_without_model_record(:failed, verification_state: verification_state_value(:verification_pending))
      create_registry_without_model_record(:synced, verification_state: verification_state_value(:verification_started))
      create_registry_without_model_record(:synced, verification_state: verification_state_value(:verification_succeeded), verification_checksum: 'abc123')
      expect(described_class.needs_verification_count(limit: 3)).to eq(1)
    end
  end

  describe '#replicator' do
    it 'builds a replicator bound to this registry model record' do
      replicator = registry_record.replicator

      expect(replicator).to be_a(described_class.replicator_class)
      expect(replicator.model_record_id).to eq(registry_record.model_record_id)
    end
  end

  describe '.persistent_checksum_mismatches' do
    before do
      subject.save!
    end

    it 'returns rows with a checksum mismatch at or above the threshold' do
      subject.update!(checksum_mismatch: true, verification_retry_count: 3)

      expect(described_class.persistent_checksum_mismatches(3)).to match_array([subject])
    end

    it 'excludes rows below the threshold' do
      subject.update!(checksum_mismatch: true, verification_retry_count: 2)

      expect(described_class.persistent_checksum_mismatches(3)).to be_empty
    end

    it 'excludes rows without a checksum mismatch' do
      subject.update!(checksum_mismatch: false, verification_retry_count: 5)

      expect(described_class.persistent_checksum_mismatches(3)).to be_empty
    end
  end

  describe '#verification_succeeded!', :aggregate_failures do
    before do
      subject.verification_started!
    end

    it 'clears checksum mismatch fields' do
      subject.update!(checksum_mismatch: true, verification_checksum_mismatched: 'abc123')
      subject.verification_checksum = 'abc123'

      expect do
        subject.verification_succeeded!
      end.to change { subject.verification_succeeded? }.from(false).to(true)

      expect(subject.checksum_mismatch).to be(false)
      expect(subject.verification_checksum_mismatched).to be_nil
    end
  end

  describe '#track_checksum_attempt!', :aggregate_failures do
    context 'when verification was not yet started' do
      it 'starts verification' do
        allow(subject).to receive(:ready_to_verify?).and_return(true)

        expect do
          subject.track_checksum_attempt! do
            'a_checksum_value'
          end
        end.to change { subject.verification_started_at }.from(nil)
      end

      context 'when the model record cannot be verified' do
        before do
          allow(registry).to receive(:ready_to_verify?).and_return(false)
        end

        context 'when the registry is already verification_disabled' do
          let(:registry) { create_registry_without_model_record(:synced, verification_state: verification_state_value(:verification_disabled)) }

          it 'leaves verification as disabled' do
            expect do
              registry.track_checksum_attempt! do
                ''
              end
            end.not_to change { registry.verification_disabled? }
          end
        end

        context 'when the registry is verification_pending' do
          let(:registry) { create_registry_without_model_record(:synced) }

          it 'changes verification to disabled' do
            expect do
              registry.track_checksum_attempt! do
                ''
              end
            end.to change { registry.verification_disabled? }.from(false).to(true)
          end
        end
      end

      context 'when the primary site is expected to checksum the model record' do
        before do
          allow(replicator).to receive(:primary_verification_succeeded?).and_return(true)
        end

        context 'comparison with primary checksum' do
          let(:replicator) { double('replicator') }
          let(:calculated_checksum) { 'abc123' }

          before do
            allow(subject).to receive(:replicator).and_return(replicator)
            allow(replicator).to receive(:matches_checksum?).with(calculated_checksum).and_return(matches_checksum)
          end

          context 'when the calculated checksum matches the primary checksum' do
            let(:matches_checksum) { true }

            it 'transitions to verification_succeeded and updates the checksum' do
              expect do
                subject.track_checksum_attempt! do
                  calculated_checksum
                end
              end.to change { subject.verification_succeeded? }.from(false).to(true)
              expect(replicator.matches_checksum?(calculated_checksum)).to eq(matches_checksum)
              expect(subject.verification_checksum).to eq(calculated_checksum)
            end
          end

          context 'when the calculated checksum does not match the primary checksum' do
            let(:matches_checksum) { false }
            let(:primary_checksum) { '123abc' }

            before do
              allow(replicator).to receive_messages(
                primary_checksum: primary_checksum,
                primary_verified_at: primary_verified_at
              )
            end

            context 'when the primary checksummed the record before this site last synced it' do
              let(:primary_verified_at) { subject.last_synced_at - 1.hour }

              it 'transitions to verification_failed and updates mismatch fields' do
                expect do
                  subject.track_checksum_attempt! do
                    calculated_checksum
                  end
                end.to change { subject.verification_failed? }.from(false).to(true)
                expect(replicator.matches_checksum?(calculated_checksum)).to eq(matches_checksum)
                expect(subject.verification_checksum).to eq(calculated_checksum)
                expect(subject.verification_checksum_mismatched).to eq(primary_checksum)
                expect(subject.checksum_mismatch).to be(true)
                expect(subject.verification_failure).to match('Checksum does not match the primary checksum')
              end
            end

            context 'when the primary checksummed the record after this site last synced it' do
              let(:primary_verified_at) { subject.last_synced_at + 1.hour }

              it 'schedules a resync instead of recording a verification failure' do
                expect do
                  subject.track_checksum_attempt! do
                    calculated_checksum
                  end
                end.to change { subject.pending? }.from(false).to(true)
                expect(subject.verification_failed?).to be(false)
                expect(subject.checksum_mismatch).to be_falsey
                expect(subject.verification_checksum_mismatched).to be_nil
                expect(subject.verification_failure).to be_nil
                expect(subject.verification_retry_count.to_i).to eq(0)
              end

              context 'when the registry carries failure fields from a prior genuine mismatch' do
                before do
                  subject.update!(
                    checksum_mismatch: true,
                    verification_checksum_mismatched: Digest::SHA256.hexdigest('old primary checksum'),
                    verification_retry_count: 3,
                    verification_retry_at: 1.hour.from_now
                  )
                end

                it 'clears them so the registry leaves the persistent_checksum_mismatches scope' do
                  expect(described_class.persistent_checksum_mismatches(3)).to match_array([subject])

                  subject.track_checksum_attempt! do
                    calculated_checksum
                  end

                  expect(subject.reload.checksum_mismatch).to be_falsey
                  expect(subject.verification_checksum_mismatched).to be_nil
                  expect(subject.verification_failure).to be_nil
                  expect(subject.verification_retry_count.to_i).to eq(0)
                  expect(subject.verification_retry_at).to be_nil
                  expect(described_class.persistent_checksum_mismatches(3)).to be_empty
                end
              end
            end

            context 'when the primary has not recorded a checksum time' do
              let(:primary_verified_at) { nil }

              it 'transitions to verification_failed' do
                expect do
                  subject.track_checksum_attempt! do
                    calculated_checksum
                  end
                end.to change { subject.verification_failed? }.from(false).to(true)
              end
            end

            context 'when this registry has no last_synced_at' do
              let(:primary_verified_at) { 1.minute.ago }

              it 'transitions to verification_failed' do
                subject.last_synced_at = nil

                expect do
                  subject.track_checksum_attempt! do
                    calculated_checksum
                  end
                end.to change { subject.verification_failed? }.from(false).to(true)
              end
            end
          end
        end
      end
    end

    context 'when verification was started' do
      it 'does not update verification_started_at' do
        allow(subject).to receive(:ready_to_verify?).and_return(true)

        subject.verification_started!
        expected = subject.verification_started_at

        subject.track_checksum_attempt! do
          'a_checksum_value'
        end

        expect(subject.verification_started_at).to be_within(1.second).of(expected)
      end
    end

    it 'yields to the checksum calculation' do
      allow(subject).to receive(:ready_to_verify?).and_return(true)

      expect do |probe|
        subject.track_checksum_attempt!(&probe)
      end.to yield_with_no_args
    end

    context 'when an error occurs while yielding' do
      it 'sets verification_failed' do
        allow(subject).to receive(:ready_to_verify?).and_return(true)

        subject.track_checksum_attempt! do
          raise 'an error'
        end

        expect(subject.reload.verification_failed?).to be_truthy
      end
    end
  end

  describe '#brand_new_pending? and .brand_new_pending' do
    # One table for the predicate and the scope, so they cannot drift apart.
    where(:traits, :attributes, :brand_new) do
      [
        [[], {}, true],
        [[:started], {}, true],
        [[:synced], {}, false],
        [[:failed], {}, false],
        [[], { last_synced_at: 1.hour.ago }, false],
        [[], { retry_at: 1.day.from_now }, false],
        [[], { retry_count: 1 }, false],
        [[], { last_sync_failure: 'foo' }, false],
        [[], { last_sync_failure: '' }, true],
        [[], { last_sync_failure: ' ' }, false],
        [[:verification_succeeded], {}, false],
        [[:verification_failed], {}, false],
        [[], { verification_state: 1 }, false],
        [[], { verified_at: 2.days.ago }, false],
        [[], { verification_started_at: 3.minutes.ago }, false],
        [[], { verification_retry_at: 3.hours.from_now }, false],
        [[], { verification_retry_count: 4 }, false],
        [[], { checksum_mismatch: true }, false],
        [[], { verification_checksum: 'abc123' }, false],
        [[], { verification_checksum_mismatched: '111111' }, false],
        [[], { verification_failure: 'foo' }, false],
        [[], { verification_failure: '' }, true],
        [[], { verification_failure: ' ' }, false]
      ]
    end

    with_them do
      it 'agrees with the expected result', :aggregate_failures do
        registry = create_registry_without_model_record(*traits, **attributes)

        expect(registry.brand_new_pending?).to eq(brand_new)
        expect(described_class.brand_new_pending.id_in(registry.id).exists?).to eq(brand_new)
      end
    end
  end

  describe '.synced_and_verified_attributes' do
    # A failed registry has non-default values in every column the state machines reset,
    # so a column they start to write later shows up as changed.
    where(:traits, :attributes) do
      [
        [[], {}],
        [
          [:failed],
          {
            retry_count: 3,
            last_sync_failure: 'foo',
            verification_retry_count: 2,
            verification_retry_at: 1.hour.ago,
            checksum_mismatch: true,
            verification_checksum_mismatched: 'b' * 40
          }
        ]
      ]
    end

    with_them do
      it 'matches what the sync and verification state machines write', :freeze_time do
        checksum = 'a' * 40
        registry = create_registry_without_model_record(*traits, **attributes)
        allow(registry).to receive(:ready_to_verify?).and_return(true)
        before_attributes = registry.reload.attributes

        registry.start!
        registry.synced!
        registry.verification_started!
        registry.verification_succeeded_with_checksum!(checksum, Time.current)

        expected = described_class.synced_and_verified_attributes(verification_checksum: checksum, time: Time.current)
        columns = expected.keys.map(&:to_s)
        # Cast through the model, because some registries store `state` as a string
        expected_values = described_class.new(expected).attributes.slice(*columns)
        after_attributes = registry.reload.attributes
        changed_columns = after_attributes.keys.reject { |column| after_attributes[column] == before_attributes[column] }
        bulk_updated = described_class.where(id: create_registry_without_model_record(*traits, **attributes).id)

        expect(columns).to include(*(changed_columns - %w[updated_at]))
        expect(after_attributes.slice(*columns)).to eq(expected_values)

        bulk_updated.update_all(expected)

        expect(bulk_updated.first.attributes.slice(*columns)).to eq(expected_values)
      end
    end
  end

  def verification_state_value(key)
    described_class.verification_state_value(key)
  end
end
