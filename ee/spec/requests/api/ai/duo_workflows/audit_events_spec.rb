# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Ai::DuoWorkflows::AuditEvents, :clean_gitlab_redis_rate_limiting, feature_category: :audit_events do
  let_it_be(:user) { create(:user) }
  let_it_be(:token) { create(:oauth_access_token, user: user, scopes: [:ai_workflows]) }
  let(:path) { "/ai/duo_workflows/workflows/#{workflow.id}/audit_events" }
  let(:valid_events) do
    [
      {
        id: SecureRandom.uuid,
        type: 'ai_llm_input_sent',
        source: '/duo_workflow_service',
        time: '2026-01-01T00:00:00Z',
        data: { model: 'claude-3' }
      }
    ]
  end

  let_it_be(:project) { create(:project) }
  let_it_be(:workflow) { create(:duo_workflows_workflow, user: user, project: project) }

  before_all do
    project.add_developer(user)
  end

  before do
    allow(Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(false)
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
    allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
      allow(authorizer).to receive(:allowed_to_use?).and_return(true)
    end
    project.update!(duo_features_enabled: true)
  end

  describe 'POST /ai/duo_workflows/workflows/:id/audit_events' do
    context 'when authenticated with ai_workflows scope' do
      it 'returns 202 with accepted payload' do
        post api(path), params: { events: valid_events },
          headers: { 'Authorization' => "Bearer #{token.plaintext_token}" }

        expect(response).to have_gitlab_http_status(:accepted)
        expect(json_response['status']).to eq('accepted')
        expect(json_response['count']).to eq(1)
      end
    end

    context 'when authenticated with a composite identity token', :request_store do
      let_it_be(:service_account) { create(:user, :ai_service_account) }
      let(:composite_token) do
        create(:oauth_access_token, user: service_account, scopes: "user:#{user.id} ai_workflows")
      end

      before do
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :read_duo_workflow, workflow).and_return(true)
        project.reload.project_setting.update!(ai_audit_events_storage_enabled: true)
      end

      it 'attributes the events to the service account and records the human in details', :aggregate_failures do
        enqueued_attrs = nil
        allow(::Ai::DuoWorkflows::ProcessAuditEventsWorker)
          .to receive(:perform_async) { |attrs| enqueued_attrs = attrs }

        post api(path), params: { events: valid_events },
          headers: { 'Authorization' => "Bearer #{composite_token.plaintext_token}" }

        expect(response).to have_gitlab_http_status(:accepted)
        expect(enqueued_attrs.first['author_id']).to eq(service_account.id)
        expect(enqueued_attrs.first['details'].with_indifferent_access).to include(
          human_author_id: user.id,
          human_author_name: user.name,
          human_author_username: user.username
        )
      end
    end

    context 'with rate limits' do
      let(:headers) { { 'Authorization' => "Bearer #{token.plaintext_token}" } }

      it 'counts the request for the user and the events for the top-level namespace', :aggregate_failures do
        expect(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
          .with(anything, user, :ai_duo_workflow_audit_event_ingest, scope: { user: user })
          .and_call_original
        expect(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
          .with(anything, user, :ai_audit_event_ingest_by_top_level_namespace,
            scope: { namespace: project.root_ancestor }, cost: valid_events.size)
          .and_call_original

        post api(path), params: { events: valid_events }, headers: headers

        expect(response).to have_gitlab_http_status(:accepted)
      end

      context 'when the batch has events the service drops' do
        let(:unknown_event) do
          { id: SecureRandom.uuid, type: 'totally_made_up_event', source: '/duo_workflow_service',
            time: '2026-01-01T00:00:00Z' }
        end

        before do
          allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?).and_call_original
        end

        it 'counts only the events it keeps for the top-level namespace' do
          post api(path), params: { events: valid_events + [unknown_event, unknown_event] }, headers: headers

          expect(Gitlab::ApplicationRateLimiter).to have_received(:throttled_request?)
            .with(anything, user, :ai_audit_event_ingest_by_top_level_namespace,
              scope: { namespace: project.root_ancestor }, cost: valid_events.size)
        end

        it 'does not count a batch with no event it keeps', :aggregate_failures do
          post api(path), params: { events: [unknown_event] }, headers: headers

          expect(response).to have_gitlab_http_status(:accepted)
          expect(Gitlab::ApplicationRateLimiter).not_to have_received(:throttled_request?)
            .with(anything, anything, :ai_audit_event_ingest_by_top_level_namespace, any_args)
        end
      end

      it 'counts the events of a namespace workflow for its top-level namespace' do
        group = create(:group, :nested)
        namespace_workflow = create(:duo_workflows_workflow, user: user, project: nil, namespace: group)
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?).and_call_original
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :read_duo_workflow, namespace_workflow).and_return(true)

        expect(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
          .with(anything, user, :ai_audit_event_ingest_by_top_level_namespace,
            scope: { namespace: group.root_ancestor }, cost: valid_events.size)
          .and_call_original

        post api("/ai/duo_workflows/workflows/#{namespace_workflow.id}/audit_events"),
          params: { events: valid_events }, headers: headers

        expect(response).to have_gitlab_http_status(:accepted)
      end

      context 'when the top-level namespace limit is exceeded' do
        before do
          allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
          allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
            .with(:ai_audit_event_ingest_by_top_level_namespace, anything).and_return(true)
        end

        it 'returns 429 with the rate limit headers', :aggregate_failures do
          post api(path), params: { events: valid_events }, headers: headers

          expect(response).to have_gitlab_http_status(:too_many_requests)
          expect(response.headers['Retry-After']).to eq(1.minute.to_i)
          expect(response.headers['RateLimit-Name']).to eq('ai_audit_event_ingest_by_top_level_namespace')
        end

        context 'when enforce_ai_duo_workflow_audit_event_ingest_user_limit is disabled' do
          before do
            stub_feature_flags(enforce_ai_duo_workflow_audit_event_ingest_user_limit: false)
          end

          it 'returns 429' do
            post api(path), params: { events: valid_events }, headers: headers

            expect(response).to have_gitlab_http_status(:too_many_requests)
          end
        end
      end

      context 'when the per-user limit is exceeded' do
        before do
          allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
          allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
            .with(:ai_duo_workflow_audit_event_ingest, anything).and_return(true)
        end

        it 'returns 429' do
          post api(path), params: { events: valid_events }, headers: headers

          expect(response).to have_gitlab_http_status(:too_many_requests)
        end

        context 'when enforce_ai_duo_workflow_audit_event_ingest_user_limit is disabled' do
          before do
            stub_feature_flags(enforce_ai_duo_workflow_audit_event_ingest_user_limit: false)
            allow(Gitlab::AuthLogger).to receive(:error).and_call_original
          end

          it 'accepts the events and logs the request over the limit', :aggregate_failures do
            post api(path), params: { events: valid_events }, headers: headers

            expect(response).to have_gitlab_http_status(:accepted)
            expect(Gitlab::AuthLogger).to have_received(:error).with(
              hash_including(message: 'Application_Rate_Limiter_Request',
                env: :ai_duo_workflow_audit_event_ingest_request_limit)
            )
          end
        end
      end
    end

    context 'when user cannot read the workflow' do
      before do
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :read_duo_workflow, workflow).and_return(false)
      end

      it 'returns 403' do
        post api(path), params: { events: valid_events },
          headers: { 'Authorization' => "Bearer #{token.plaintext_token}" }

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'when unauthenticated' do
      it 'returns 401' do
        post api(path), params: { events: valid_events }

        expect(response).to have_gitlab_http_status(:unauthorized)
      end
    end

    context 'when workflow belongs to a different user' do
      let_it_be(:other_user) { create(:user) }
      let_it_be(:other_token) { create(:oauth_access_token, user: other_user, scopes: [:ai_workflows]) }

      it 'returns 404' do
        post api(path), params: { events: valid_events },
          headers: { 'Authorization' => "Bearer #{other_token.plaintext_token}" }

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when events param is missing' do
      it 'returns 400' do
        post api(path), params: {}, headers: { 'Authorization' => "Bearer #{token.plaintext_token}" }

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end

    context 'when batch exceeds max size' do
      let(:oversized_events) do
        Array.new(501) do
          { id: SecureRandom.uuid, type: 'ai_llm_input_sent', source: '/', time: '2026-01-01T00:00:00Z' }
        end
      end

      it 'returns 400' do
        post api(path), params: { events: oversized_events },
          headers: { 'Authorization' => "Bearer #{token.plaintext_token}" }

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end

    context 'when an event is missing time' do
      let(:event_without_time) do
        [{ id: SecureRandom.uuid, type: 'ai_llm_input_sent', source: '/duo_workflow_service' }]
      end

      it 'returns 400 rather than accepting the event with a fabricated timestamp' do
        post api(path), params: { events: event_without_time },
          headers: { 'Authorization' => "Bearer #{token.plaintext_token}" }

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end

    context 'when an event has an unparseable time' do
      let(:event_with_bad_time) do
        [{ id: SecureRandom.uuid, type: 'ai_llm_input_sent', source: '/duo_workflow_service', time: 'not-a-date' }]
      end

      it 'returns 400 rather than silently stamping the current time' do
        post api(path), params: { events: event_with_bad_time },
          headers: { 'Authorization' => "Bearer #{token.plaintext_token}" }

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end

    context 'when an event has a type not in the allowlist' do
      let(:event_with_unknown_type) do
        [{
          id: SecureRandom.uuid,
          type: 'totally_made_up_event',
          source: '/duo_workflow_service',
          time: '2026-01-01T00:00:00Z'
        }]
      end

      it 'drops the unknown event, accepts the request, and reports it in the response' do
        expect do
          post api(path), params: { events: event_with_unknown_type },
            headers: { 'Authorization' => "Bearer #{token.plaintext_token}" }
        end.not_to change { ::AuditEvents::AiAuditEvent.count }

        expect(response).to have_gitlab_http_status(:accepted)
        expect(json_response['count']).to eq(0)
        expect(json_response['dropped_unknown_event_types']).to eq(['totally_made_up_event'])
      end
    end

    context 'when an event is a session lifecycle event' do
      let(:lifecycle_events) do
        %w[ai_agent_session_started ai_agent_session_ended ai_agent_session_resumed].map do |type|
          { id: SecureRandom.uuid, type: type, source: '/duo_workflow_service', time: '2026-01-01T00:00:00Z' }
        end
      end

      it 'accepts the start and end and drops the resume, which only GitLab records' do
        post api(path), params: { events: lifecycle_events },
          headers: { 'Authorization' => "Bearer #{token.plaintext_token}" }

        expect(response).to have_gitlab_http_status(:accepted)
        expect(json_response).to include('count' => 2, 'dropped_unknown_event_types' => ['ai_agent_session_resumed'])
      end
    end
  end
end
