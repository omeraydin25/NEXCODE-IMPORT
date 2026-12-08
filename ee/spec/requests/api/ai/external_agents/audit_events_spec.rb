# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Ai::ExternalAgents::AuditEvents, :clean_gitlab_redis_rate_limiting,
  feature_category: :software_composition_analysis do
  let_it_be_with_reload(:group) do
    group = create(:group)
    group.namespace_settings.update_column(:duo_external_agents_enabled, true)
    group
  end

  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:other_user) { create(:user, developer_of: project) }
  let_it_be(:identity) do
    create(:ai_agent_identity, user: user, project: project,
      agent_type: 'claude-code', machine_fingerprint: 'a' * 64)
  end

  let_it_be_with_reload(:session) do
    create(:ai_governance_session, :external,
      namespace: project.project_namespace,
      project: project,
      user: user,
      source: :claude_code_glab,
      status: :running,
      agent_type: 'claude-code')
  end

  let(:base_path) { "/projects/#{project.id}/ai_agent/audit_events" }
  let(:cloud_event_id) { SecureRandom.uuid }
  let(:valid_params) do
    {
      session_id: session.id,
      events: [
        {
          event_name: 'ai_tool_invoked',
          cloud_event_id: cloud_event_id,
          occurred_at: Time.current.iso8601,
          details: { tool_name: 'Bash' }
        }
      ]
    }
  end

  before do
    stub_licensed_features(ai_catalog: true)
    project.reload.project_setting.update!(ai_governance_enabled: true)
  end

  describe 'POST /api/v4/projects/:id/ai_agent/audit_events' do
    subject(:post_request) { post api(base_path, user), params: valid_params }

    it 'accepts events and returns 202' do
      post_request

      expect(response).to have_gitlab_http_status(:accepted)
      expect(json_response['status']).to eq('accepted')
      expect(json_response['count']).to eq(1)
    end

    it 'tracks the accepted events', :clean_gitlab_redis_shared_state do
      expect { post_request }
        .to trigger_internal_events('post_external_agent_audit_events')
        .with(user: user, project: project, additional_properties: { label: 'claude-code', value: 1 })
        .and increment_usage_metrics('counts.count_total_post_external_agent_audit_events').by(1)
    end

    context 'when an event has details just under the size limit' do
      let(:output) { 'a' * (API::Ai::ExternalAgents::AuditEvents::MAX_DETAILS_BYTES - '{"output":""}'.bytesize) }
      let(:valid_params) { super().tap { |params| params[:events].first[:details] = { output: output } } }

      it 'accepts the event' do
        post_request

        expect(response).to have_gitlab_http_status(:accepted)
        expect(json_response['count']).to eq(1)
      end
    end

    context 'when an event fails validation' do
      using RSpec::Parameterized::TableSyntax

      where(:event_change, :reason, :message) do
        { occurred_at: 2.hours.from_now.iso8601 } | 'occurred_at_in_future' |
          'occurred_at cannot be more than 1 hour in the future'
        { occurred_at: 91.days.ago.iso8601 } | 'occurred_at_too_old' |
          'occurred_at cannot be more than 90 days in the past'
        { details: { output: 'a' * 32.kilobytes } } | 'details_too_large' |
          'details payload too large (max 32 KB per event)'
      end

      with_them do
        let(:valid_params) { super().tap { |params| params[:events].first.merge!(event_change) } }

        it 'returns bad request and tracks the rejection', :clean_gitlab_redis_shared_state do
          expect { post_request }
            .to trigger_internal_events('reject_external_agent_audit_events')
            .with(user: user, project: project, additional_properties: { property: reason, value: 1 })
            .and increment_usage_metrics('counts.count_total_reject_external_agent_audit_events').by(1)
            .and not_trigger_internal_events('post_external_agent_audit_events')

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['message']).to eq("400 Bad request - #{message}")
        end
      end
    end

    it 'enqueues a ProcessAuditEventsWorker job when AI audit events are stored' do
      project.reload.project_setting.update!(ai_audit_events_storage_enabled: true)

      expect { post_request }.to change { Ai::DuoWorkflows::ProcessAuditEventsWorker.jobs.size }.by(1)
    end

    it 'attributes the events to the IP of the request, not the user sign-in IP' do
      project.reload.project_setting.update!(ai_audit_events_storage_enabled: true)
      User.find(user.id).update_column(:current_sign_in_ip, '203.0.113.42')
      enqueued = nil
      allow(Ai::DuoWorkflows::ProcessAuditEventsWorker).to receive(:perform_async) { |attrs| enqueued = attrs }

      post api(base_path, user), params: valid_params, env: { 'REMOTE_ADDR' => '192.0.2.10' }

      expect(enqueued.first['ip_address'].to_s).to eq('192.0.2.10')
      expect(enqueued.first['details'].with_indifferent_access[:ip_address]).to eq('192.0.2.10')
    end

    it 'does not enqueue a ProcessAuditEventsWorker job when AI audit events are not stored or streamed' do
      expect { post_request }.not_to change { Ai::DuoWorkflows::ProcessAuditEventsWorker.jobs.size }
      expect(response).to have_gitlab_http_status(:accepted)
    end

    it 'records a sync for the session agent identity' do
      session.update!(agent_identity: identity)

      expect { post_request }.to change { identity.reload.last_synced_at }.from(nil)
    end

    it 'does not record a sync for a revoked agent identity' do
      session.update!(agent_identity: identity)
      identity.update_column(:revoked_at, Time.current)

      expect { post_request }.not_to change { identity.reload.last_synced_at }
    end

    context 'when the session has ended', :sidekiq_inline do
      let(:lifecycle_event_names) { Ai::ExternalAgents::Sessions::AuditEventService::EVENT_NAMES.values }

      def post_events(*event_names, occurred_at: Time.current.iso8601)
        events = event_names.map do |event_name|
          { event_name: event_name, cloud_event_id: SecureRandom.uuid, occurred_at: occurred_at }
        end

        post api(base_path, user), params: { session_id: session.id, events: events }
      end

      def complete_session
        patch api("/projects/#{project.id}/ai_agent/sessions/#{session.id}", user), params: { status: 'completed' }
      end

      def stored_events
        AuditEvents::AiAuditEvent.for_ai_governance_session(session.id).order(:created_at, :id)
      end

      def session_event_names
        stored_events.where(event_name: lifecycle_event_names).pluck(:event_name)
      end

      before do
        project.reload.project_setting.update!(ai_audit_events_storage_enabled: true)
        travel_to(1.hour.ago) { complete_session }
      end

      it 'reopens the session once and lets it end again' do
        post_events('ai_tool_invoked')

        expect(response).to have_gitlab_http_status(:accepted)
        expect(session.reload).to have_attributes(status: 'running', session_finished_at: nil)
        expect(session_event_names).to eq(%w[ai_agent_session_ended ai_agent_session_resumed])

        travel_to(1.minute.from_now) { post_events('ai_tool_invoked') }

        expect(session_event_names).to eq(%w[ai_agent_session_ended ai_agent_session_resumed])

        travel_to(2.minutes.from_now) { complete_session }

        expect(session.reload).to be_finished
        expect(session_event_names).to eq(%w[ai_agent_session_ended ai_agent_session_resumed ai_agent_session_ended])
      end

      it 'records the resume at the whole second the event is stored at' do
        now = Time.current.floor
        travel_to(now + 0.9.seconds) { post_events('ai_tool_invoked', occurred_at: (now + 0.7.seconds).iso8601(3)) }

        expect(stored_events.where.not(event_name: 'ai_agent_session_ended').pluck(:event_name, :created_at))
          .to contain_exactly(['ai_tool_invoked', now], ['ai_agent_session_resumed', now])
      end

      it 'does not reopen the session for an event type it drops' do
        post_events('unknown_event_type')

        expect(session.reload).to be_finished
        expect(session_event_names).to eq(%w[ai_agent_session_ended])
      end

      context 'when the batch has session lifecycle events' do
        it 'drops them as unknown event types and does not reopen the session' do
          post_events(*lifecycle_event_names)

          expect(response).to have_gitlab_http_status(:accepted)
          expect(json_response).to include('count' => 0, 'dropped_unknown_event_types' => lifecycle_event_names.sort)
          expect(session.reload).to be_finished
          expect(stored_events.pluck(:event_name)).to eq(%w[ai_agent_session_ended])
        end

        it 'stores the other events in the batch' do
          post_events('ai_tool_invoked', *lifecycle_event_names)

          expect(json_response).to include('count' => 1, 'dropped_unknown_event_types' => lifecycle_event_names.sort)
          expect(stored_events.pluck(:event_name))
            .to contain_exactly('ai_agent_session_ended', 'ai_tool_invoked', 'ai_agent_session_resumed')
        end
      end

      context 'when AI audit events are not stored' do
        before do
          project.reload.project_setting.update!(ai_audit_events_storage_enabled: false)
        end

        it 'still reopens the session' do
          post_events('ai_tool_invoked')

          expect(session.reload).to be_running
        end
      end

      context 'when ai_agent_session_reopen is disabled' do
        before do
          stub_feature_flags(ai_agent_session_reopen: false)
        end

        it 'stores the events and leaves the session ended' do
          post_events('ai_tool_invoked')

          expect(json_response['count']).to eq(1)
          expect(session.reload).to be_finished
          expect(session_event_names).to eq(%w[ai_agent_session_ended])
        end
      end
    end

    it 'records no session event for a running session', :sidekiq_inline do
      project.reload.project_setting.update!(ai_audit_events_storage_enabled: true)

      post_request

      expect(session.reload).to be_running
      expect(AuditEvents::AiAuditEvent.for_ai_governance_session(session.id).pluck(:event_name))
        .to eq(%w[ai_tool_invoked])
    end

    context 'with multiple events' do
      let(:valid_params) do
        {
          session_id: session.id,
          events: [
            {
              event_name: 'ai_tool_invoked',
              cloud_event_id: SecureRandom.uuid,
              occurred_at: Time.current.iso8601,
              details: { tool_name: 'Bash' }
            },
            {
              event_name: 'ai_tool_invoked',
              cloud_event_id: SecureRandom.uuid,
              occurred_at: Time.current.iso8601,
              details: { tool_name: 'Edit' }
            }
          ]
        }
      end

      it 'accepts all events' do
        post_request

        expect(response).to have_gitlab_http_status(:accepted)
        expect(json_response['count']).to eq(2)
      end
    end

    context 'with an unknown event type' do
      let(:valid_params) do
        super().merge(events: [
          {
            event_name: 'unknown_event_type',
            cloud_event_id: SecureRandom.uuid,
            occurred_at: Time.current.iso8601
          }
        ])
      end

      it 'returns accepted with dropped event types noted' do
        post_request

        expect(response).to have_gitlab_http_status(:accepted)
        expect(json_response['count']).to eq(0)
        expect(json_response['dropped_unknown_event_types']).to include('unknown_event_type')
      end
    end

    context 'with an invalid cloud_event_id format' do
      let(:valid_params) do
        super().merge(events: [
          {
            event_name: 'ai_tool_invoked',
            cloud_event_id: 'not-a-uuid',
            occurred_at: Time.current.iso8601
          }
        ])
      end

      it 'returns bad request' do
        post_request

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end

    context 'when session does not exist' do
      let(:valid_params) { super().merge(session_id: 999999) }

      it 'returns not found' do
        post_request

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when session belongs to another user' do
      let_it_be(:other_session) do
        create(:ai_governance_session, :external,
          namespace: project.project_namespace,
          project: project,
          user: other_user,
          source: :claude_code_glab,
          status: :running,
          agent_type: 'claude-code')
      end

      let(:valid_params) { super().merge(session_id: other_session.id) }

      it 'returns forbidden' do
        post_request

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'when not authenticated' do
      it 'returns unauthorized' do
        post api(base_path), params: valid_params

        expect(response).to have_gitlab_http_status(:unauthorized)
      end
    end

    context 'when feature flag is disabled' do
      before do
        stub_feature_flags(ai_agent_session_tracking: false)
      end

      it 'returns not found' do
        post_request

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when license is not available' do
      before do
        stub_licensed_features(ai_catalog: false)
      end

      it 'returns forbidden' do
        post_request

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'when duo_external_agents_enabled is false' do
      before do
        group.namespace_settings.update_column(:duo_external_agents_enabled, false)
      end

      it 'still accepts events' do
        post_request

        expect(response).to have_gitlab_http_status(:accepted)
      end
    end

    context 'when ai_governance_enabled is false for the project' do
      before do
        project.reload.project_setting.update!(ai_governance_enabled: false)
      end

      it 'returns not found' do
        post_request

        expect(response).to have_gitlab_http_status(:not_found)
        expect(json_response['message']).to eq('404 AI agent governance Not Found')
      end
    end

    context 'when the ai_governance_session_gate feature flag is disabled' do
      before do
        stub_feature_flags(ai_governance_session_gate: false)
      end

      context 'when ai_governance_enabled is false for the project' do
        before do
          project.reload.project_setting.update!(ai_governance_enabled: false)
        end

        it 'still accepts events' do
          post_request

          expect(response).to have_gitlab_http_status(:accepted)
        end
      end

      context 'when duo_external_agents_enabled is false' do
        before do
          group.namespace_settings.update_column(:duo_external_agents_enabled, false)
        end

        it 'returns forbidden' do
          post_request

          expect(response).to have_gitlab_http_status(:forbidden)
        end
      end
    end

    it_behaves_like 'authorizing granular token permissions', :create_ai_agent_audit_event do
      let(:boundary_object) { project }
      let(:request) do
        post api(base_path, personal_access_token: pat), params: valid_params
      end
    end

    context 'when events array is empty' do
      let(:valid_params) { super().merge(events: []) }

      it 'returns bad request' do
        post_request

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end

    context 'when batch exceeds maximum size' do
      let(:valid_params) do
        super().merge(
          events: Array.new(::Ai::DuoWorkflows::IngestAuditEventsService::MAX_EVENTS_PER_REQUEST + 1) do
            {
              event_name: 'ai_tool_invoked',
              cloud_event_id: SecureRandom.uuid,
              occurred_at: Time.current.iso8601
            }
          end
        )
      end

      it 'returns bad request' do
        post_request

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end

    context 'when events include unknown event types alongside valid ones' do
      let(:valid_params) do
        super().merge(
          events: [
            {
              event_name: 'ai_tool_invoked',
              cloud_event_id: SecureRandom.uuid,
              occurred_at: Time.current.iso8601
            },
            {
              event_name: 'unknown_event',
              cloud_event_id: SecureRandom.uuid,
              occurred_at: Time.current.iso8601
            }
          ]
        )
      end

      it 'accepts valid events and notes dropped unknown types' do
        post_request

        expect(response).to have_gitlab_http_status(:accepted)
        expect(json_response['count']).to eq(1)
        expect(json_response['dropped_unknown_event_types']).to include('unknown_event')
      end
    end

    context 'when user is not a project member' do
      let(:non_member) { create(:user) }

      it 'returns not found' do
        post api(base_path, non_member), params: valid_params

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when the top-level namespace limit is exceeded' do
      before do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?).and_call_original
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
          .with(anything, anything, :ai_audit_event_ingest_by_top_level_namespace, anything)
          .and_return(true)
      end

      it 'returns 429' do
        post_request

        expect(response).to have_gitlab_http_status(:too_many_requests)
      end
    end

    it 'counts the events for the top-level namespace' do
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?).and_call_original

      expect(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
        .with(anything, user, :ai_audit_event_ingest_by_top_level_namespace,
          scope: { namespace: project.root_ancestor }, cost: valid_params[:events].size)
        .and_call_original

      post_request

      expect(response).to have_gitlab_http_status(:accepted)
    end

    context 'when the batch has events the service drops' do
      let(:unknown_event) do
        { event_name: 'unknown_event_type', cloud_event_id: SecureRandom.uuid, occurred_at: Time.current.iso8601 }
      end

      before do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?).and_call_original
      end

      it 'counts only the events it keeps for the top-level namespace' do
        events = valid_params[:events]

        post api(base_path, user), params: valid_params.merge(events: events + [unknown_event, unknown_event])

        expect(Gitlab::ApplicationRateLimiter).to have_received(:throttled_request?)
          .with(anything, user, :ai_audit_event_ingest_by_top_level_namespace,
            scope: { namespace: project.root_ancestor }, cost: events.size)
      end

      it 'does not count a batch with no event it keeps', :aggregate_failures do
        post api(base_path, user), params: valid_params.merge(events: [unknown_event])

        expect(response).to have_gitlab_http_status(:accepted)
        expect(Gitlab::ApplicationRateLimiter).not_to have_received(:throttled_request?)
          .with(anything, anything, :ai_audit_event_ingest_by_top_level_namespace, any_args)
      end
    end

    context 'when the rate limit is exceeded' do
      before do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?).and_return(true)
        allow(Gitlab::ApplicationRateLimiter).to receive(:interval)
          .with(:ai_agent_audit_event_ingest)
          .and_return(60)
      end

      it 'returns 429' do
        post_request

        expect(response).to have_gitlab_http_status(:too_many_requests)
      end
    end

    context 'when cloud_event_id is a duplicate' do
      it 'returns accepted -- deduplication is handled by the worker' do
        post_request
        post_request

        expect(response).to have_gitlab_http_status(:accepted)
        expect(json_response['count']).to eq(1)
      end
    end
  end
end
