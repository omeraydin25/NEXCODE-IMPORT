# frozen_string_literal: true

RSpec.shared_examples 'streamer streaming audit events' do |scope|
  let_it_be(:group, freeze: false) { create(:group) if scope == :group }
  let_it_be(:audit_event, freeze: false) do
    if scope == :group
      create(:audit_events_group_audit_event, target_group: group)
    else
      create(:audit_events_instance_audit_event)
    end
  end

  let(:event_type) { 'event_type_filters_created' }
  let(:streamer) { described_class.new(event_type, audit_event) }

  describe '#streamable?' do
    subject(:check_streamable) { streamer.streamable? }

    context 'when audit events licensed feature is false' do
      before do
        if scope == :group
          allow(audit_event.root_group_entity).to receive(:licensed_feature_available?)
            .with(:external_audit_events).and_return(false)
        else
          stub_licensed_features(external_audit_events: false)
        end
      end

      it { is_expected.to be_falsey }
    end

    context 'when audit events licensed feature is true' do
      before do
        if scope == :group
          allow(audit_event.root_group_entity).to receive(:licensed_feature_available?)
            .with(:external_audit_events).and_return(true)
        else
          stub_licensed_features(external_audit_events: true)
        end
      end

      context 'when there is an active destination with no event type filters' do
        before do
          if scope == :group
            create(:audit_events_group_external_streaming_destination, :http, group: audit_event.root_group_entity)
          else
            create(:audit_events_instance_external_streaming_destination, :http)
          end
        end

        it { is_expected.to be_truthy }

        it 'runs the destination query only once when called again' do
          streamer.streamable?

          expect { streamer.streamable? }.not_to exceed_query_limit(0)
        end
      end

      context 'when there is an active destination with a matching event type filter' do
        before do
          destination = if scope == :group
                          create(:audit_events_group_external_streaming_destination, :http,
                            group: audit_event.root_group_entity)
                        else
                          create(:audit_events_instance_external_streaming_destination, :http)
                        end

          if scope == :group
            create(:audit_events_group_event_type_filters,
              external_streaming_destination: destination,
              audit_event_type: event_type)
          else
            create(:audit_events_instance_event_type_filters,
              external_streaming_destination: destination,
              audit_event_type: event_type)
          end
        end

        it { is_expected.to be_truthy }
      end

      context 'when all active destinations have event type filters that do not match' do
        before do
          destination = if scope == :group
                          create(:audit_events_group_external_streaming_destination, :http,
                            group: audit_event.root_group_entity)
                        else
                          create(:audit_events_instance_external_streaming_destination, :http)
                        end

          if scope == :group
            create(:audit_events_group_event_type_filters,
              external_streaming_destination: destination,
              audit_event_type: 'event_type_filters_deleted')
          else
            create(:audit_events_instance_event_type_filters,
              external_streaming_destination: destination,
              audit_event_type: 'event_type_filters_deleted')
          end
        end

        it { is_expected.to be_falsey }
      end

      context 'when one destination has no filters and another has a non-matching filter' do
        before do
          if scope == :group
            create(:audit_events_group_external_streaming_destination, :http,
              group: audit_event.root_group_entity)
            filtered_destination = create(:audit_events_group_external_streaming_destination, :gcp,
              group: audit_event.root_group_entity)
            create(:audit_events_group_event_type_filters,
              external_streaming_destination: filtered_destination,
              audit_event_type: 'event_type_filters_deleted')
          else
            create(:audit_events_instance_external_streaming_destination, :http)
            filtered_destination = create(:audit_events_instance_external_streaming_destination, :gcp)
            create(:audit_events_instance_event_type_filters,
              external_streaming_destination: filtered_destination,
              audit_event_type: 'event_type_filters_deleted')
          end
        end

        it { is_expected.to be_truthy }
      end

      context 'when event_type is blank and a destination has filters that would not match' do
        let(:event_type) { '' }

        before do
          destination = if scope == :group
                          create(:audit_events_group_external_streaming_destination, :http,
                            group: audit_event.root_group_entity)
                        else
                          create(:audit_events_instance_external_streaming_destination, :http)
                        end

          if scope == :group
            create(:audit_events_group_event_type_filters,
              external_streaming_destination: destination,
              audit_event_type: 'event_type_filters_deleted')
          else
            create(:audit_events_instance_event_type_filters,
              external_streaming_destination: destination,
              audit_event_type: 'event_type_filters_deleted')
          end
        end

        it 'matches the per-destination allowed_to_stream? behavior and returns true' do
          is_expected.to be_truthy
        end
      end

      context 'with denylist filters' do
        let(:filter_factory) do
          scope == :group ? :audit_events_group_event_type_filters : :audit_events_instance_event_type_filters
        end

        let(:streaming_scope) { scope }

        def create_destination(category = :http)
          if streaming_scope == :group
            create(:audit_events_group_external_streaming_destination, category,
              group: audit_event.root_group_entity)
          else
            create(:audit_events_instance_external_streaming_destination, category)
          end
        end

        def create_deny_filter(destination, audit_event_type)
          create(filter_factory, external_streaming_destination: destination,
            audit_event_type: audit_event_type, kind: :deny)
        end

        context 'when the only destination denylists the event type' do
          before do
            create_deny_filter(create_destination, event_type)
          end

          it { is_expected.to be_falsey }
        end

        context 'when the only destination denylists a different event type' do
          before do
            create_deny_filter(create_destination, 'event_type_filters_deleted')
          end

          it { is_expected.to be_truthy }
        end

        context 'when the destination denylists the event type and allowlists a different one' do
          before do
            destination = create_destination
            create_deny_filter(destination, event_type)
            create(filter_factory, external_streaming_destination: destination,
              audit_event_type: 'event_type_filters_deleted')
          end

          it { is_expected.to be_falsey }
        end

        context 'when one destination denylists the event type and another has no filters' do
          before do
            create_deny_filter(create_destination, event_type)
            create_destination(:gcp)
          end

          it { is_expected.to be_truthy }
        end

        context 'when event_type is blank and the destination has a deny filter' do
          let(:event_type) { '' }

          before do
            create_deny_filter(create_destination, 'event_type_filters_deleted')
          end

          it { is_expected.to be_truthy }
        end
      end
    end
  end

  describe '#destinations' do
    subject(:get_streamer_destinations) { streamer.destinations }

    context 'when no valid destinations exist' do
      before do
        if scope == :group
          audit_event.root_group_entity.external_audit_event_streaming_destinations.update_all(active: false)
        else
          AuditEvents::Instance::ExternalStreamingDestination.update_all(active: false)
        end
      end

      it { is_expected.to be_empty }
    end

    context 'when some active destinations exist' do
      before do
        if scope == :group
          audit_event.root_group_entity.external_audit_event_streaming_destinations.update_all(active: false)
        else
          AuditEvents::Instance::ExternalStreamingDestination.update_all(active: false)
        end
      end

      let!(:destination) do
        if scope == :group
          group = audit_event.root_group_entity.reload
          create(:audit_events_group_external_streaming_destination, :http, group: group)
        else
          create(:audit_events_instance_external_streaming_destination, :http)
        end
      end

      it 'returns only the active destinations' do
        expect(get_streamer_destinations).to contain_exactly(destination)
        expect(destination.active).to be_truthy
      end
    end

    context 'when valid destinations exist' do
      before do
        audit_event.root_group_entity_id = group.id if scope == :group
      end

      let!(:destination) do
        if scope == :group
          group = audit_event.root_group_entity.reload
          create(:audit_events_group_external_streaming_destination, :http, group: group)
        else
          create(:audit_events_instance_external_streaming_destination, :http)
        end
      end

      it 'returns the correct destination' do
        expect(get_streamer_destinations).to contain_exactly(destination)
      end
    end
  end

  describe '#execute' do
    subject(:execute_streaming) { streamer.execute }

    context 'with real destinations, event type filters and namespace filters' do
      let(:streaming_scope) { scope }

      let!(:event) do
        if streaming_scope == :group
          audit_event
        else
          create(:audit_events_instance_audit_event, target_type: 'Group', target_id: create(:group).id)
        end
      end

      # The filters never match the event namespace, so every destination checks every filter.
      def create_destination_with_filters(filter_count)
        if streaming_scope == :group
          destination = create(:audit_events_group_external_streaming_destination, :http, group: group)
          create(:audit_events_group_event_type_filters, external_streaming_destination: destination,
            audit_event_type: event_type)
          create_list(:group, filter_count, parent: group).each do |subgroup|
            create(:audit_events_streaming_group_namespace_filters, external_streaming_destination: destination,
              namespace: subgroup)
          end
        else
          destination = create(:audit_events_instance_external_streaming_destination, :http)
          create(:audit_events_instance_event_type_filters, external_streaming_destination: destination,
            audit_event_type: event_type)
          create_list(:audit_events_streaming_instance_namespace_filters, filter_count,
            external_streaming_destination: destination)
        end
      end

      def execute_with_new_streamer
        described_class.new(event_type, event.class.find(event.id)).execute
      end

      before do
        stub_licensed_features(external_audit_events: true)
      end

      it 'does not run more queries when destinations and filters are added' do
        create_destination_with_filters(1)
        execute_with_new_streamer

        control = ActiveRecord::QueryRecorder.new { execute_with_new_streamer }

        create_destination_with_filters(3)

        expect { execute_with_new_streamer }.not_to exceed_query_limit(control)
      end
    end

    context 'when streamable' do
      before do
        allow(streamer).to receive(:streamable?).and_return(true)
        # These examples assert the legacy single-object stream path; the batch
        # (array) schema is exercised separately in the destination specs.
        stub_feature_flags(audit_event_streaming_via_nats: false)
      end

      context 'when there are active destinations' do
        let(:active_destination1) do
          if scope == :group
            instance_double(AuditEvents::Group::ExternalStreamingDestination, category: 'http')
          else
            instance_double(AuditEvents::Instance::ExternalStreamingDestination, category: 'http')
          end
        end

        let(:active_destination2) do
          if scope == :group
            instance_double(AuditEvents::Group::ExternalStreamingDestination, category: 'gcp')
          else
            instance_double(AuditEvents::Instance::ExternalStreamingDestination, category: 'gcp')
          end
        end

        before do
          allow(streamer).to receive(:destinations).and_return([active_destination1, active_destination2])

          allow(active_destination1).to receive(:allowed_to_stream?).with(event_type, audit_event).and_return(true)
          allow(active_destination2).to receive(:allowed_to_stream?).with(event_type, audit_event).and_return(true)
        end

        context 'when one destination fails' do
          let(:active_destination1) do
            if scope == :group
              instance_double(AuditEvents::Group::ExternalStreamingDestination,
                id: 1, name: 'failing_destination', category: 'http')
            else
              instance_double(AuditEvents::Instance::ExternalStreamingDestination,
                id: 1, name: 'failing_destination', category: 'http')
            end
          end

          let(:active_destination2) do
            if scope == :group
              instance_double(AuditEvents::Group::ExternalStreamingDestination,
                id: 2, name: 'successful_destination', category: 'gcp')
            else
              instance_double(AuditEvents::Instance::ExternalStreamingDestination,
                id: 2, name: 'successful_destination', category: 'gcp')
            end
          end

          let(:outcome_class) { AuditEvents::Streaming::Outcome }
          let(:delivered) { outcome_class.new }

          before do
            allow(streamer).to receive(:destinations).and_return([active_destination1, active_destination2])
          end

          it 'continues with other destinations and tracks the error' do
            failing_stream_destination = instance_double(AuditEvents::Streaming::Destinations::HttpStreamDestination)
            successful_stream_destination = instance_double(
              AuditEvents::Streaming::Destinations::GoogleCloudLoggingStreamDestination
            )

            expect(AuditEvents::Streaming::Destinations::HttpStreamDestination)
              .to receive(:new)
              .with(event_type, audit_event, active_destination1)
              .and_return(failing_stream_destination)

            expect(AuditEvents::Streaming::Destinations::GoogleCloudLoggingStreamDestination)
              .to receive(:new)
              .with(event_type, audit_event, active_destination2)
              .and_return(successful_stream_destination)

            failure = outcome_class.new(error: RuntimeError.new('Unexpected error'), error_category: :internal_error)
            expect(failing_stream_destination).to receive(:deliver).and_return(failure)

            expect(successful_stream_destination).to receive(:deliver).and_return(delivered)

            expect(Gitlab::ErrorTracking).to receive(:track_exception)
              .with(
                an_instance_of(RuntimeError),
                hash_including(
                  destination_id: 1,
                  destination_name: 'failing_destination',
                  destination_category: 'http'
                )
              )

            execute_streaming
          end

          it 'continues with other destinations and logs user-config errors without Sentry alerts' do
            failing_stream_destination = instance_double(AuditEvents::Streaming::Destinations::HttpStreamDestination)
            successful_stream_destination = instance_double(
              AuditEvents::Streaming::Destinations::GoogleCloudLoggingStreamDestination
            )

            expect(AuditEvents::Streaming::Destinations::HttpStreamDestination)
              .to receive(:new)
              .with(event_type, audit_event, active_destination1)
              .and_return(failing_stream_destination)

            expect(AuditEvents::Streaming::Destinations::GoogleCloudLoggingStreamDestination)
              .to receive(:new)
              .with(event_type, audit_event, active_destination2)
              .and_return(successful_stream_destination)

            failure = outcome_class.new(error: URI::InvalidURIError.new('Invalid URL'), error_category: :invalid_config)
            expect(failing_stream_destination).to receive(:deliver).and_return(failure)

            expect(successful_stream_destination).to receive(:deliver).and_return(delivered)

            expect(Gitlab::ErrorTracking).to receive(:log_exception)
              .with(
                an_instance_of(URI::InvalidURIError),
                hash_including(
                  destination_id: 1,
                  destination_name: 'failing_destination',
                  destination_category: 'http'
                )
              )
            expect(Gitlab::ErrorTracking).not_to receive(:track_exception)

            execute_streaming
          end

          context 'when a GCP destination raises a user-config error' do
            let(:active_destination1) do
              if scope == :group
                instance_double(AuditEvents::Group::ExternalStreamingDestination,
                  id: 1, name: 'failing_gcp_destination', category: 'gcp')
              else
                instance_double(AuditEvents::Instance::ExternalStreamingDestination,
                  id: 1, name: 'failing_gcp_destination', category: 'gcp')
              end
            end

            let(:active_destination2) do
              if scope == :group
                instance_double(AuditEvents::Group::ExternalStreamingDestination,
                  id: 2, name: 'successful_http_destination', category: 'http')
              else
                instance_double(AuditEvents::Instance::ExternalStreamingDestination,
                  id: 2, name: 'successful_http_destination', category: 'http')
              end
            end

            # A rejected token request carries the response; one without it means googleauth ran out of retries.
            [
              [OpenSSL::PKey::RSAError, -> { OpenSSL::PKey::RSAError.new('invalid private key') }, :invalid_config],
              [
                Signet::AuthorizationError,
                -> { Signet::AuthorizationError.new('unauthorized', response: Faraday::Response.new(status: 401)) },
                :auth
              ]
            ].each do |error_class, build_error, expected_error_category|
              context "with #{error_class}" do
                it 'continues with other destinations and logs without Sentry alerts' do
                  failing_stream_destination = AuditEvents::Streaming::Destinations::GoogleCloudLoggingStreamDestination
                    .new(event_type, audit_event, active_destination1)
                  successful_stream_destination = instance_double(
                    AuditEvents::Streaming::Destinations::HttpStreamDestination
                  )

                  expect(AuditEvents::Streaming::Destinations::GoogleCloudLoggingStreamDestination)
                    .to receive(:new)
                    .with(event_type, audit_event, active_destination1)
                    .and_return(failing_stream_destination)

                  expect(AuditEvents::Streaming::Destinations::HttpStreamDestination)
                    .to receive(:new)
                    .with(event_type, audit_event, active_destination2)
                    .and_return(successful_stream_destination)

                  allow(failing_stream_destination).to receive(:stream).and_raise(build_error.call)
                  allow(AuditEvents::Streaming::Destinations::GoogleCloudLoggingStreamDestination)
                    .to receive(:for_batch).with(active_destination1).and_return(failing_stream_destination)
                  allow(failing_stream_destination).to receive(:stream_batch).and_raise(build_error.call)
                  expect(successful_stream_destination).to receive(:deliver).and_return(delivered)

                  expect(Gitlab::ErrorTracking).to receive(:log_exception)
                    .with(
                      an_instance_of(error_class),
                      hash_including(
                        destination_id: 1,
                        destination_name: 'failing_gcp_destination',
                        destination_category: 'gcp',
                        error_category: expected_error_category
                      )
                    )
                  expect(Gitlab::ErrorTracking).not_to receive(:track_exception)
                  expect(AuditEvents::Streaming::CircuitBreaker).to receive(:record_failure).with(active_destination1)

                  execute_streaming
                end
              end
            end
          end
        end
      end

      context 'when destinations is empty' do
        before do
          allow(streamer).to receive(:destinations).and_return([])
        end

        it 'does not attempt any streaming' do
          expect(AuditEvents::Streaming::Destinations::HttpStreamDestination).not_to receive(:new)
          expect(AuditEvents::Streaming::Destinations::GoogleCloudLoggingStreamDestination).not_to receive(:new)
          expect(AuditEvents::Streaming::Destinations::AmazonS3StreamDestination).not_to receive(:new)

          execute_streaming
        end
      end
    end

    context 'when not streamable' do
      before do
        allow(streamer).to receive(:streamable?).and_return(false)
      end

      it 'does not execute streaming' do
        expect(streamer).not_to receive(:destinations)
        expect(AuditEvents::Streaming::Destinations::HttpStreamDestination).not_to receive(:new)

        execute_streaming
      end
    end
  end
end
