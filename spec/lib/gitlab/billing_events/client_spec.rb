# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::BillingEvents::Client, :freeze_time, feature_category: :application_instrumentation do
  let_it_be(:namespace) { create(:group) }
  let_it_be(:project) { create(:project, namespace: namespace) }
  let_it_be(:user) { create(:user) }

  let(:event_type) { 'secrets_read' }
  let(:category) { 'Gitlab::SecretManager::AuditCallback' }
  let(:unit_of_measure) { 'request' }
  let(:quantity) { 1 }
  let(:metadata) { { mount_path: '/secrets/group-123' } }
  let(:idempotency_key) { 'secrets_read:req-abc-123' }

  let(:required_args) do
    {
      event_type: event_type,
      category: category,
      unit_of_measure: unit_of_measure,
      quantity: quantity,
      namespace: namespace
    }
  end

  before do
    allow(Gitlab::Tracking).to receive(:billing_event).and_return(true)
  end

  describe '.track_billing_event' do
    it 'delegates to an instance' do
      expect_next_instance_of(described_class) do |client|
        expect(client).to receive(:track_billing_event).with(**required_args)
      end

      described_class.track_billing_event(**required_args)
    end
  end

  describe '.track_billing_snapshot' do
    it 'delegates to an instance' do
      expect_next_instance_of(described_class) do |client|
        expect(client).to receive(:track_billing_snapshot).with(**required_args)
      end

      described_class.track_billing_snapshot(**required_args)
    end
  end

  describe '#local_persistence_enabled?' do
    it 'defaults to false, so usage is emitted rather than stored' do
      expect(described_class.new.local_persistence_enabled?).to be(false)
    end
  end

  describe '#track_billing_snapshot' do
    subject(:track) { described_class.new.track_billing_snapshot(**args) }

    let(:args) { required_args.merge(idempotency_key: idempotency_key) }

    it 'emits over the network exactly as track_billing_event does' do
      track

      expect(Gitlab::Tracking).to have_received(:billing_event).with(
        category,
        event_type,
        context: [an_instance_of(SnowplowTracker::SelfDescribingJson)]
      )
    end

    context 'with an explicit event_id' do
      subject(:track) { described_class.new.track_billing_snapshot(**args.merge(event_id: explicit_event_id)) }

      let(:explicit_event_id) { '0b6f9c4e-6a52-5c38-9f7e-2d8c1f4a7b10' }

      it 'sends the explicit event_id unchanged on the billing event' do
        track

        expect(Gitlab::Tracking).to have_received(:billing_event) do |_cat, _action, context:|
          data = context.first.to_json[:data]
          expect(data[:event_id]).to eq(explicit_event_id)
        end
      end
    end
  end

  describe '#track_billing_event' do
    subject(:track) { described_class.new.track_billing_event(**args) }

    let(:args) { required_args.merge(idempotency_key: idempotency_key) }

    shared_examples 'an invalid event_id is skipped' do
      it 'logs a warning and does not track', :aggregate_failures do
        allow(Gitlab::AppLogger).to receive(:warn)

        expect { track }.not_to trigger_internal_events('usage_billing_event')

        expect(Gitlab::AppLogger).to have_received(:warn).with(
          hash_including(
            message: 'BillingEvents: invalid event_id, skipping event',
            event_type: event_type,
            event_id_class: invalid_event_id.class.name
          )
        )
        expect(Gitlab::Tracking).not_to have_received(:billing_event)
      end
    end

    it 'sends a billing event via Gitlab::Tracking.billing_event' do
      track

      expect(Gitlab::Tracking).to have_received(:billing_event).with(
        category,
        event_type,
        context: [an_instance_of(SnowplowTracker::SelfDescribingJson)]
      )
    end

    it 'fires a usage_billing_event internal event for correlation' do
      expect { track }
        .to trigger_internal_events('usage_billing_event')
        .with(
          category: category,
          user: nil,
          namespace: namespace,
          project: nil,
          additional_properties: {
            label: Digest::UUID.uuid_v5(Gitlab::GlobalAnonymousId.instance_uuid, idempotency_key),
            property: event_type
          }
        )
    end

    context 'with user and project' do
      let(:args) { required_args.merge(user: user, project: project, idempotency_key: idempotency_key) }

      it 'passes user and project to the internal event' do
        expect { track }
          .to trigger_internal_events('usage_billing_event')
          .with(
            category: category,
            user: user,
            namespace: namespace,
            project: project,
            additional_properties: {
              label: an_instance_of(String),
              property: event_type
            }
          )
      end
    end

    it 'builds a billing context with the correct schema and fields' do
      track

      expect(Gitlab::Tracking).to have_received(:billing_event) do |_cat, _action, context:|
        data = context.first.to_json[:data]
        expect(data).to include(
          event_type: event_type,
          unit_of_measure: unit_of_measure,
          quantity: quantity,
          timestamp: Time.current.iso8601
        )
      end
    end

    context 'without an event_id and without an idempotency_key' do
      let(:args) { required_args }

      it 'logs a warning and does not track', :aggregate_failures do
        allow(Gitlab::AppLogger).to receive(:warn)

        expect { track }.not_to trigger_internal_events('usage_billing_event')

        expect(Gitlab::AppLogger).to have_received(:warn).with(
          hash_including(
            message: 'BillingEvents: invalid event_id, skipping event',
            event_type: event_type,
            event_id_class: 'NilClass'
          )
        )
        expect(Gitlab::Tracking).not_to have_received(:billing_event)
      end
    end

    it 'generates a deterministic event_id from the key', :aggregate_failures do
      track

      expect(Gitlab::Tracking).to have_received(:billing_event) do |_cat, _action, context:|
        data = context.first.to_json[:data]
        expected_id = Digest::UUID.uuid_v5(
          Gitlab::GlobalAnonymousId.instance_uuid,
          idempotency_key
        )
        expect(data[:event_id]).to eq(expected_id)
      end
    end

    it 'produces the same event_id on retry' do
      2.times { described_class.new.track_billing_event(**args) }

      event_ids = []
      expect(Gitlab::Tracking).to have_received(:billing_event).twice do |_cat, _action, context:|
        event_ids << context.first.to_json[:data][:event_id]
      end
      expect(event_ids.uniq.size).to eq(1)
    end

    context 'with an explicit event_id' do
      let(:explicit_event_id) { '0b6f9c4e-6a52-5c38-9f7e-2d8c1f4a7b10' }
      let(:args) { required_args.merge(event_id: explicit_event_id) }

      it 'sends the explicit event_id unchanged on the billing event' do
        track

        expect(Gitlab::Tracking).to have_received(:billing_event) do |_cat, _action, context:|
          data = context.first.to_json[:data]
          expect(data[:event_id]).to eq(explicit_event_id)
        end
      end

      it 'logs the explicit event_id', :aggregate_failures do
        allow(Gitlab::AppLogger).to receive(:info)

        track

        expect(Gitlab::AppLogger).to have_received(:info).with(
          hash_including(message: 'BillingEvents: billing event tracked', event_id: explicit_event_id)
        )
        expect(Gitlab::AppLogger).to have_received(:info).with(
          hash_including(message: 'BillingEvents: internal event tracked', event_id: explicit_event_id)
        )
      end

      it 'uses the explicit event_id as the internal event label' do
        expect { track }
          .to trigger_internal_events('usage_billing_event')
          .with(
            category: category,
            user: nil,
            namespace: namespace,
            project: nil,
            additional_properties: { label: explicit_event_id, property: event_type }
          )
      end

      context 'when the tracker does not emit the event' do
        before do
          allow(Gitlab::Tracking).to receive(:billing_event).and_return(false)
          allow(Gitlab::AppLogger).to receive(:info)
        end

        it 'logs the explicit event_id on the skipped emission' do
          track

          expect(Gitlab::AppLogger).to have_received(:info).with(
            hash_including(message: 'BillingEvents: billing event emission skipped', event_id: explicit_event_id)
          )
        end
      end

      context 'when Gitlab::Tracking raises an error' do
        before do
          allow(Gitlab::Tracking).to receive(:billing_event).and_raise(StandardError, 'boom')
        end

        it 'tracks the exception with the explicit event_id' do
          expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
            an_instance_of(StandardError),
            hash_including(message: 'BillingEvents: tracking failed', event_id: explicit_event_id)
          )

          track
        end
      end

      context 'with an idempotency_key as well' do
        let(:args) do
          required_args.merge(event_id: explicit_event_id, idempotency_key: 'secrets_read:req-abc-123')
        end

        it 'sends the explicit event_id instead of the one derived from the key' do
          track

          expect(Gitlab::Tracking).to have_received(:billing_event) do |_cat, _action, context:|
            data = context.first.to_json[:data]
            expect(data[:event_id]).to eq(explicit_event_id)
          end
        end
      end
    end

    context 'with a blank explicit event_id' do
      where(:blank_event_id) { [nil, '', '  '] }

      with_them do
        context 'with an idempotency_key' do
          let(:args) { required_args.merge(event_id: blank_event_id, idempotency_key: 'secrets_read:req-abc-123') }

          it 'derives the event_id from the key' do
            track

            expect(Gitlab::Tracking).to have_received(:billing_event) do |_cat, _action, context:|
              data = context.first.to_json[:data]
              expected_id = Digest::UUID.uuid_v5(
                Gitlab::GlobalAnonymousId.instance_uuid,
                'secrets_read:req-abc-123'
              )
              expect(data[:event_id]).to eq(expected_id)
            end
          end
        end

        context 'without an idempotency_key' do
          let(:args) { required_args.merge(event_id: blank_event_id) }

          it 'logs a warning and does not track', :aggregate_failures do
            allow(Gitlab::AppLogger).to receive(:warn)

            expect { track }.not_to trigger_internal_events('usage_billing_event')

            expect(Gitlab::AppLogger).to have_received(:warn).with(
              hash_including(message: 'BillingEvents: invalid event_id, skipping event')
            )
            expect(Gitlab::Tracking).not_to have_received(:billing_event)
          end
        end
      end
    end

    context 'with an invalid explicit event_id' do
      where(:invalid_event_id) { [12_345, 'abc', 'a' * 256] }

      with_them do
        let(:args) { required_args.merge(event_id: invalid_event_id) }

        it_behaves_like 'an invalid event_id is skipped'

        context 'with an idempotency_key' do
          let(:args) { required_args.merge(event_id: invalid_event_id, idempotency_key: idempotency_key) }

          it_behaves_like 'an invalid event_id is skipped'
        end
      end
    end

    context 'with custom timestamp' do
      let(:custom_time) { Time.utc(2026, 6, 15, 0, 0, 0) }
      let(:args) { required_args.merge(timestamp: custom_time, idempotency_key: idempotency_key) }

      it 'uses the provided timestamp instead of Time.current' do
        track

        expect(Gitlab::Tracking).to have_received(:billing_event) do |_cat, _action, context:|
          data = context.first.to_json[:data]
          expect(data[:timestamp]).to eq(custom_time.iso8601)
        end
      end
    end

    context 'without custom timestamp' do
      it 'defaults to Time.current' do
        track

        expect(Gitlab::Tracking).to have_received(:billing_event) do |_cat, _action, context:|
          data = context.first.to_json[:data]
          expect(data[:timestamp]).to eq(Time.current.iso8601)
        end
      end
    end

    context 'with namespace' do
      it 'includes namespace_id and root_namespace_id' do
        track

        expect(Gitlab::Tracking).to have_received(:billing_event) do |_cat, _action, context:|
          data = context.first.to_json[:data]
          expect(data).to include(
            namespace_id: namespace.id,
            root_namespace_id: namespace.root_ancestor.id
          )
        end
      end
    end

    context 'with project' do
      let(:args) { required_args.merge(project: project, idempotency_key: idempotency_key) }

      it 'includes project_id' do
        track

        expect(Gitlab::Tracking).to have_received(:billing_event) do |_cat, _action, context:|
          data = context.first.to_json[:data]
          expect(data[:project_id]).to eq(project.id)
        end
      end
    end

    context 'with user' do
      let(:args) { required_args.merge(user: user, idempotency_key: idempotency_key) }

      it 'includes subject and global_user_id', :aggregate_failures do
        track

        expect(Gitlab::Tracking).to have_received(:billing_event) do |_cat, _action, context:|
          data = context.first.to_json[:data]
          expect(data).to include(
            subject: user.id.to_s,
            subject_type: 'User'
          )
          expect(data[:global_user_id]).to be_present
        end
      end
    end

    context 'with metadata' do
      let(:args) { required_args.merge(metadata: metadata, idempotency_key: idempotency_key) }

      it 'includes metadata in the context' do
        track

        expect(Gitlab::Tracking).to have_received(:billing_event) do |_cat, _action, context:|
          data = context.first.to_json[:data]
          expect(data[:metadata]).to eq(metadata)
        end
      end
    end

    context 'without metadata' do
      it 'does not include metadata key in the context' do
        track

        expect(Gitlab::Tracking).to have_received(:billing_event) do |_cat, _action, context:|
          data = context.first.to_json[:data]
          expect(data).not_to have_key(:metadata)
        end
      end
    end

    it 'includes instance-level fields', :aggregate_failures do
      track

      expect(Gitlab::Tracking).to have_received(:billing_event) do |_cat, _action, context:|
        data = context.first.to_json[:data]
        expect(data).to include(
          instance_version: Gitlab.version_info.to_s,
          host_name: Gitlab.config.gitlab.host
        )
        expect(data[:instance_id]).to be_present
        expect(data[:unique_instance_id]).to be_present
        expect(data[:correlation_id]).to be_present
      end
    end

    it 'logs a success message including namespace_id' do
      allow(Gitlab::AppLogger).to receive(:info)

      track

      expect(Gitlab::AppLogger).to have_received(:info).with(
        hash_including(
          message: 'BillingEvents: billing event tracked',
          namespace_id: namespace.id
        )
      )
    end

    context 'when the tracker does not emit the event' do
      before do
        allow(Gitlab::Tracking).to receive(:billing_event).and_return(false)
        allow(Gitlab::AppLogger).to receive(:info)
      end

      it 'logs that emission was skipped instead of tracked', :aggregate_failures do
        track

        expect(Gitlab::AppLogger).to have_received(:info).with(
          hash_including(
            message: 'BillingEvents: billing event emission skipped',
            event_type: event_type,
            namespace_id: namespace.id
          )
        )
        expect(Gitlab::AppLogger).not_to have_received(:info).with(
          hash_including(message: 'BillingEvents: billing event tracked')
        )
      end

      it 'still tracks the internal event' do
        expect { track }
          .to trigger_internal_events('usage_billing_event')
          .with(
            category: category,
            user: nil,
            namespace: namespace,
            project: nil,
            additional_properties: {
              label: Digest::UUID.uuid_v5(Gitlab::GlobalAnonymousId.instance_uuid, idempotency_key),
              property: event_type
            }
          )
      end
    end

    context 'with invalid quantity' do
      where(:invalid_quantity) { [0, -1, -0.5, nil, 'string'] }

      with_them do
        let(:args) { required_args.merge(quantity: invalid_quantity) }

        it 'logs a warning and does not track', :aggregate_failures do
          expect(Gitlab::AppLogger).to receive(:warn).with(
            hash_including(message: 'BillingEvents: invalid quantity')
          )

          track

          expect(Gitlab::Tracking).not_to have_received(:billing_event)
        end
      end
    end

    context 'when Gitlab::Tracking raises an error' do
      before do
        allow(Gitlab::Tracking).to receive(:billing_event).and_raise(StandardError, 'boom')
      end

      it 'tracks the exception with billing context and does not raise', :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
          an_instance_of(StandardError),
          hash_including(
            message: 'BillingEvents: tracking failed',
            event_type: event_type,
            event_id: an_instance_of(String),
            namespace_id: namespace.id
          )
        )

        expect { track }.not_to raise_error
      end
    end

    context 'without a namespace' do
      let(:args) { required_args.merge(namespace: nil, idempotency_key: idempotency_key) }

      it 'sends an instance-level event with no namespace fields', :aggregate_failures do
        track

        expect(Gitlab::Tracking).to have_received(:billing_event) do |_cat, _action, context:|
          data = context.first.to_json[:data]
          expect(data).to include(event_type: event_type, unit_of_measure: unit_of_measure, quantity: quantity)
          expect(data[:unique_instance_id]).to be_present
          expect(data).to exclude(:namespace_id, :root_namespace_id)
        end
      end

      it 'does not report an error' do
        expect(Gitlab::ErrorTracking).not_to receive(:track_exception)

        track
      end

      it 'logs the tracked event with no namespace fields', :aggregate_failures do
        allow(Gitlab::AppLogger).to receive(:info)

        track

        expect(Gitlab::AppLogger).to have_received(:info).with(
          a_hash_including(
            message: 'BillingEvents: billing event tracked',
            event_type: event_type,
            quantity: quantity
          ).and(exclude(:namespace_id, :root_namespace_id))
        )
        expect(Gitlab::AppLogger).to have_received(:info).with(
          hash_including(message: 'BillingEvents: internal event tracked', event_type: event_type)
        )
      end

      it 'fires a usage_billing_event internal event with no namespace' do
        expect { track }
          .to trigger_internal_events('usage_billing_event')
          .with(
            category: category,
            user: nil,
            namespace: nil,
            project: nil,
            additional_properties: {
              label: Digest::UUID.uuid_v5(Gitlab::GlobalAnonymousId.instance_uuid, idempotency_key),
              property: event_type
            }
          )
      end

      context 'when the tracker does not emit the event' do
        before do
          allow(Gitlab::Tracking).to receive(:billing_event).and_return(false)
          allow(Gitlab::AppLogger).to receive(:info)
        end

        it 'logs that emission was skipped, with no namespace fields' do
          track

          expect(Gitlab::AppLogger).to have_received(:info).with(
            a_hash_including(
              message: 'BillingEvents: billing event emission skipped',
              event_type: event_type,
              quantity: quantity,
              quantity_kind: described_class::COUNTER
            ).and(exclude(:namespace_id, :root_namespace_id))
          )
        end
      end

      context 'when Gitlab::Tracking raises an error' do
        let(:error) { StandardError.new('boom') }

        before do
          allow(Gitlab::Tracking).to receive(:billing_event).and_raise(error)
        end

        it 'tracks that error and does not raise', :aggregate_failures do
          expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
            error,
            hash_including(message: 'BillingEvents: tracking failed', event_type: event_type)
          )

          expect { track }.not_to raise_error
        end
      end
    end

    context 'when Gitlab::InternalEvents.track_event raises an error' do
      before do
        allow(Gitlab::InternalEvents).to receive(:track_event).and_raise(StandardError, 'internal event boom')
      end

      it 'tracks the exception and does not raise', :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
          an_instance_of(StandardError),
          hash_including(event_type: event_type)
        )

        expect { track }.not_to raise_error
      end
    end

    it 'defaults realm to SM and deployment_type to self-managed', :aggregate_failures do
      track

      expect(Gitlab::Tracking).to have_received(:billing_event) do |_cat, _action, context:|
        data = context.first.to_json[:data]
        expect(data[:realm]).to eq('SM')
        expect(data[:deployment_type]).to eq('self-managed')
      end
    end
  end
end
