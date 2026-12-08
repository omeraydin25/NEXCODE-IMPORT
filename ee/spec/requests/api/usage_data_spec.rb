# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::UsageData, feature_category: :service_ping do
  let_it_be_with_reload(:personal_namespace) { create(:namespace) }
  let_it_be_with_reload(:user) do
    create(:user, namespace: personal_namespace, organizations: [personal_namespace.organization])
  end

  describe 'POST /usage_data/track_event' do
    let(:endpoint) { '/usage_data/track_event' }
    let(:project) { nil }
    let(:namespace) { nil }

    shared_examples 'ai event endpoint' do
      let(:additional_properties) do
        {
          unique_tracking_id: "abc",
          suggestion_size: 100,
          language: 'ruby',
          timestamp: 1.month.ago.to_s,
          branch_name: 'foo',
          ide_name: 'IDE',
          ide_vendor: 'Vendor',
          ide_version: '1.2.3',
          extension_name: 'extension',
          extension_version: '2.3.4',
          language_server_version: '3.4.5',
          model_name: 'ModelName',
          model_engine: 'ModelEngine'
        }
      end

      before do
        stub_application_setting(usage_ping_enabled: true, use_clickhouse_for_analytics: true)
      end

      def expect_track_events
        expect(Gitlab::InternalEvents).to receive(:track_event)
          .with(
            event_name,
            additional_properties: additional_properties,
            project: project,
            namespace: namespace,
            user: user,
            send_snowplow_event: false
          ).and_call_original

        # rubocop:disable RSpec/ExpectGitlabTracking -- Need to verify Snowplow params directly here
        expect(Gitlab::Tracking).not_to receive(:event).with(anything, event_name, anything)
        # rubocop:enable RSpec/ExpectGitlabTracking
      end

      def assert_db_events
        UsageEvents::DumpWriteBufferCronWorker.new.perform
        ClickHouse::DumpWriteBufferWorker.new.perform(Ai::UsageEvent.clickhouse_table_name)
        expect(Ai::UsageEvent.first.attributes).to match(hash_including(expected_pg_event))
        expect(ClickHouse::Client.select("SELECT * FROM #{Ai::UsageEvent.clickhouse_table_name}", :main).first)
          .to match(hash_including(expected_ch_event))
      end

      def make_request
        post api(endpoint, user), as: :json, params: {
          event: event_name,
          project_id: project&.id,
          namespace_id: namespace&.id,
          additional_properties: additional_properties
        }
      end

      # rack-test sends no User-Agent, so the request middleware resolves the client to api.
      let(:expected_extras) { additional_properties.except(:timestamp).merge(client_type: 'api') }
      let(:expected_timestamp) { DateTime.parse(additional_properties[:timestamp]) }

      let(:expected_pg_event) do
        {
          user_id: user.id,
          event: event_name,
          timestamp: expected_timestamp,
          namespace_id: project&.reload&.project_namespace&.id || namespace&.id,
          extras: expected_extras,
          organization_id: personal_namespace.organization&.id
        }.with_indifferent_access
      end

      let(:expected_ch_event) do
        {
          user_id: user.id,
          event: Ai::UsageEvent.events[event_name],
          timestamp: expected_timestamp,
          namespace_path: project&.reload&.project_namespace&.traversal_path(with_organization: false) ||
            namespace&.traversal_path(with_organization: false) || '0/',
          extras: expected_extras.to_json
        }.with_indifferent_access
      end

      it 'triggers AI tracking without project or namespace' do
        expect_track_events
        make_request
        expect(response).to have_gitlab_http_status(:ok)
        assert_db_events
      end

      context 'when project is passed' do
        let_it_be(:project) { create(:project) }

        it 'triggers AI tracking with project' do
          expect_track_events
          make_request
          expect(response).to have_gitlab_http_status(:ok)
          assert_db_events
        end
      end

      context 'when namespace is passed' do
        let_it_be(:namespace) { create(:namespace) }

        it 'triggers AI tracking with namespace' do
          expect_track_events
          make_request
          expect(response).to have_gitlab_http_status(:ok)
          assert_db_events
        end
      end

      context 'when both project and namespace are passed' do
        let_it_be(:project) { create(:project) }
        let_it_be(:namespace) { create(:namespace) }

        it 'triggers AI tracking with both project and namespace' do
          expect_track_events
          make_request
          expect(response).to have_gitlab_http_status(:ok)
          assert_db_events
        end
      end
    end

    %w[code_suggestion_shown_in_ide
      code_suggestion_accepted_in_ide
      code_suggestion_rejected_in_ide].each do |event|
      context "for #{event} event", :click_house do
        let(:event_name) { event }

        it_behaves_like 'ai event endpoint'
      end
    end

    %w[tool_succeeded_duo_chat tool_failed_duo_chat].each do |event|
      context "for #{event} event", :click_house do
        let(:event_name) { event }

        it_behaves_like 'ai event endpoint' do
          let(:additional_properties) do
            {
              session_id: '42',
              tool_name: 'create_issue',
              flow_type: 'chat',
              trigger_source: 'web_chat',
              model: 'claude-3-5-sonnet'
            }
          end

          let(:expected_extras) { additional_properties.merge(session_id: 42, client_type: 'api') }
          # Web chat does not send a timestamp, so the server assigns one at ingestion.
          let(:expected_timestamp) { be_within(1.minute).of(Time.current) }
        end
      end
    end
  end

  describe 'AI usage events buffer admission' do
    let(:ai_event) { 'code_suggestion_shown_in_ide' }
    let(:other_event) { 'web_ide_viewed' }
    let(:token_event) do
      { event: 'report_duo_chat_token_usage',
        additional_properties: { usage: { 'claude' => { 'input_tokens' => 1, 'output_tokens' => 1 } } } }
    end

    let(:pg_depth) { 0 }
    let(:clickhouse_depth) { 0 }
    let(:token_usage_depth) { 0 }
    let(:pg_limit) { (Ai::UsageEvent.write_buffer.class::MAX_PENDING * 0.8).to_i }
    let(:clickhouse_limit) { (ClickHouse::WriteBuffer::MAX_PENDING * 0.8).to_i }
    let(:token_usage_limit) { (Ai::TokenDailyUsage.write_buffer.class::MAX_PENDING * 0.8).to_i }
    let(:counter) { instance_double(Prometheus::Client::Counter, increment: nil) }

    before do
      stub_application_setting(usage_ping_enabled: true)
      allow(Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(true)

      allow(Ai::UsageEvent.write_buffer).to receive(:pending).and_return(pg_depth)
      allow(Ai::TokenDailyUsage.write_buffer).to receive(:pending).and_return(token_usage_depth)
      allow(ClickHouse::WriteBuffer).to receive(:pending).with('ai_usage_events').and_return(clickhouse_depth)
      allow(Gitlab::Metrics).to receive(:counter).and_call_original
      allow(Gitlab::Metrics).to receive(:counter)
        .with(:gitlab_ai_usage_events_admission_rejected_total, anything).and_return(counter)
    end

    def event_params(event)
      event.is_a?(Hash) ? event : { event: event }
    end

    shared_examples 'a request that is admitted' do
      it 'processes the events' do
        expect(Gitlab::InternalEvents).to receive(:track_event).exactly(events.size).times

        make_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(counter).not_to have_received(:increment)
      end
    end

    shared_examples 'a request that is rejected' do
      it 'answers 429 with Retry-After and processes nothing' do
        expect(Gitlab::InternalEvents).not_to receive(:track_event)

        make_request

        expect(response).to have_gitlab_http_status(:too_many_requests)
        expect(response.headers['Retry-After']).to eq(180)
        expect(counter).to have_received(:increment).once
      end

      it 'does not charge the request to the rate limit' do
        expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled_request?)

        make_request
      end
    end

    shared_examples 'buffer admission' do
      context 'when the flag is off' do
        let(:pg_depth) { pg_limit }

        before do
          stub_feature_flags(ai_usage_events_buffer_admission: false)
        end

        it_behaves_like 'a request that is admitted'
      end

      context 'when the flag is on' do
        context 'when all buffers are below 80% of their caps' do
          let(:pg_depth) { pg_limit - 1 }
          let(:token_usage_depth) { token_usage_limit - 1 }
          let(:clickhouse_depth) { clickhouse_limit - 1 }

          it_behaves_like 'a request that is admitted'
        end

        context 'when the PostgreSQL buffer reaches 80% of its cap' do
          let(:pg_depth) { pg_limit }

          it_behaves_like 'a request that is rejected'
        end

        context 'when only the token daily usage buffer reaches 80% of its cap' do
          let(:token_usage_depth) { token_usage_limit }
          let(:events) { [token_event] }

          # The API does not forward `usage`, so no event in this request can write that buffer.
          it_behaves_like 'a request that is admitted'
        end

        context 'when the ClickHouse buffer reaches 80% of its cap' do
          let(:clickhouse_depth) { clickhouse_limit }

          context 'when ClickHouse analytics is enabled' do
            it_behaves_like 'a request that is rejected'
          end

          context 'when ClickHouse analytics is disabled' do
            before do
              allow(Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(false)
            end

            it_behaves_like 'a request that is admitted'
          end
        end

        context 'when a buffer is full and the request has no AI event' do
          let(:pg_depth) { pg_limit }
          let(:events) { [other_event] }

          it_behaves_like 'a request that is admitted'

          it 'does not read the buffer depth' do
            make_request

            expect(Ai::UsageEvent.write_buffer).not_to have_received(:pending)
          end
        end

        context 'when the PostgreSQL depth check fails' do
          before do
            allow(Ai::UsageEvent.write_buffer).to receive(:pending).and_raise(::Redis::CannotConnectError)
          end

          it_behaves_like 'a request that is admitted'
        end

        context 'when the PostgreSQL depth check fails and the ClickHouse buffer reaches 80% of its cap' do
          let(:clickhouse_depth) { clickhouse_limit }

          before do
            allow(Ai::UsageEvent.write_buffer).to receive(:pending).and_raise(::Redis::CannotConnectError)
          end

          it_behaves_like 'a request that is rejected'
        end

        context 'when the ClickHouse depth check fails' do
          let(:error) { RedisClient::ReadTimeoutError.new }

          before do
            allow(ClickHouse::WriteBuffer).to receive(:pending).with('ai_usage_events').and_raise(error)
          end

          it_behaves_like 'a request that is admitted'

          it 'tracks the error' do
            allow(Gitlab::ErrorTracking).to receive(:track_exception)

            make_request

            expect(Gitlab::ErrorTracking).to have_received(:track_exception).with(error)
          end
        end
      end
    end

    describe 'POST /usage_data/track_event' do
      let(:events) { [ai_event] }

      def make_request
        post api('/usage_data/track_event', user), as: :json, params: event_params(events.first)
      end

      it_behaves_like 'buffer admission'
    end

    describe 'POST /usage_data/track_events' do
      let(:events) { [other_event, ai_event] }

      def make_request
        post api('/usage_data/track_events', user), as: :json, params: { events: events.map { |e| event_params(e) } }
      end

      it_behaves_like 'buffer admission'
    end
  end
end
