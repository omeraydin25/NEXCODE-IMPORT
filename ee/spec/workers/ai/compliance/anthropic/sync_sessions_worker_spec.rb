# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Compliance::Anthropic::SyncSessionsWorker, :freeze_time, feature_category: :ai_governance do
  let_it_be(:group) { create(:group) }
  let_it_be(:member) { create(:user, developer_of: group) }
  let_it_be_with_reload(:integration) do
    create(:ai_compliance_anthropic_integration, namespace: group, enabled: true)
  end

  let(:sessions_url) { 'https://api.anthropic.com/v1/compliance/apps/sessions/local' }
  let(:window_start) { 12.hours.ago.utc.iso8601 }
  let(:walk_started_at) { Time.current.utc.iso8601 }
  let(:page_token) { nil }
  let(:next_page) { nil }
  let(:params) { {} }
  let(:sessions) { [claude_code_session('clls_01member', member.email)] }
  let(:expected_query) { { 'updated_at.gte' => window_start, 'limit' => '500' } }
  let(:max_failures) { Ai::Compliance::Anthropic::Integration::MAX_CONSECUTIVE_FAILURES }

  let!(:list_request) do
    stub_request(:get, sessions_url)
      .with(query: expected_query)
      .to_return(
        status: 200,
        body: { data: sessions, next_page: next_page }.to_json,
        headers: { 'Content-Type' => 'application/json' }
      )
  end

  subject(:perform) { described_class.new.perform(integration.id, page_token, params) }

  def claude_code_session(id, email, product_surface: 'claude_code')
    {
      'type' => 'compliance_local_session',
      'id' => id,
      'product_surface' => product_surface,
      'created_at' => '2026-07-01T10:00:00Z',
      'user' => { 'id' => "user_#{id}", 'email_address' => email }
    }
  end

  it 'has the worker attributes the ingestion pipeline relies on', :aggregate_failures do
    expect(described_class.get_concurrency_limit).to eq(10)
    expect(described_class.get_urgency).to eq(:throttled)
    expect(described_class.get_sidekiq_options['retry']).to eq(0)
    expect(described_class.worker_has_external_dependencies?).to be(true)
    expect(described_class.database_health_check_attrs).to include(
      gitlab_schema: :gitlab_main,
      tables: [:ai_governance_sessions]
    )
  end

  it_behaves_like 'an idempotent worker' do
    let(:job_args) { [integration.id, nil, {}] }

    # perform_multiple runs Sidekiq inline; don't run the transcript walk.
    before do
      allow(Ai::Compliance::Anthropic::SyncTranscriptWorker).to receive(:perform_async)
    end

    it 'records each session once however many times it runs' do
      expect { perform_idempotent_work }.to change { Ai::Governance::Session.count }.by(1)
    end
  end

  describe '#perform' do
    it 'lists the trailing 12 hour window, one full page at a time' do
      perform

      expect(list_request).to have_been_requested.once
    end

    context 'when the integration has completed a walk before' do
      before do
        integration.update!(last_successful_sync_at: last_successful_sync_at)
      end

      context 'when the last walk completed within the trailing 12 hours' do
        let(:last_successful_sync_at) { 6.hours.ago }

        it 'still lists the trailing 12 hour window' do
          perform

          expect(list_request).to have_been_requested.once
        end
      end

      context 'when the last walk completed more than 12 hours ago' do
        let(:last_successful_sync_at) { 2.days.ago }
        let(:window_start) { (2.days + 1.hour).ago.utc.iso8601 }

        it 'lists from an hour before the last completed walk' do
          perform

          expect(list_request).to have_been_requested.once
        end

        context 'when the list has another page' do
          let(:next_page) { 'page_second' }

          it 'enqueues the next page with the same window' do
            expect(described_class).to receive(:perform_async).with(
              integration.id, 'page_second', { 'updated_at_gte' => window_start, 'walk_started_at' => walk_started_at }
            )

            perform
          end
        end
      end

      context 'when the last walk completed between 11 and 12 hours ago' do
        let(:last_successful_sync_at) { 11.5.hours.ago }
        let(:window_start) { 12.5.hours.ago.utc.iso8601 }

        it 'lists from an hour before the last completed walk' do
          perform

          expect(list_request).to have_been_requested.once
        end
      end

      context 'when the last walk completed exactly 13 hours ago' do
        let(:last_successful_sync_at) { 13.hours.ago }
        let(:window_start) { 14.hours.ago.utc.iso8601 }

        it 'lists from an hour before the last completed walk' do
          perform

          expect(list_request).to have_been_requested.once
        end
      end

      context 'when the last completed walk is in the future' do
        let(:last_successful_sync_at) { 1.hour.from_now }

        it 'lists the trailing 12 hour window' do
          perform

          expect(list_request).to have_been_requested.once
        end
      end

      context 'when the last walk completed just inside the 7-day cap' do
        let(:last_successful_sync_at) { 6.days.ago }
        let(:window_start) { (6.days + 1.hour).ago.utc.iso8601 }

        it 'lists from an hour before the last completed walk' do
          perform

          expect(list_request).to have_been_requested.once
        end
      end

      context 'when the overlap takes the start just past the 7-day cap' do
        let(:last_successful_sync_at) { (7.days - 30.minutes).ago }
        let(:window_start) { 7.days.ago.utc.iso8601 }

        it 'lists no further back than 7 days' do
          perform

          expect(list_request).to have_been_requested.once
        end
      end

      context 'when the last walk completed more than 7 days ago' do
        let(:last_successful_sync_at) { 30.days.ago }
        let(:window_start) { 7.days.ago.utc.iso8601 }

        it 'lists no further back than 7 days' do
          perform

          expect(list_request).to have_been_requested.once
        end
      end
    end

    it 'records a session for the resolved user', :aggregate_failures do
      expect { perform }.to change { Ai::Governance::Session.count }.by(1)

      expect(Ai::Governance::Session.last).to have_attributes(
        namespace_id: group.id,
        user_id: member.id,
        external_xid: 'clls_01member',
        source: 'claude_code_compliance_api'
      )
    end

    it 'does not create a workflow row' do
      expect { perform }.not_to change { Ai::DuoWorkflows::Workflow.count }
    end

    it 'logs how the page was handled' do
      worker = described_class.new

      expect(worker).to receive(:log_hash_metadata_on_done).with(
        { sessions_listed: 1, sessions_recorded: 1, sessions_dropped: 0, sessions_skipped: 0, sessions_failed: 0 }
      )

      worker.perform(integration.id, page_token, params)
    end

    context 'when a session comes from another product surface' do
      let(:sessions) { [claude_code_session('clls_01cowork', member.email, product_surface: 'cowork')] }

      it 'skips it without resolving the user', :aggregate_failures do
        expect_next_instance_of(Ai::Compliance::Anthropic::UserResolver) do |resolver|
          expect(resolver).not_to receive(:resolve)
        end

        expect { perform }.not_to change { Ai::Governance::Session.count }
      end
    end

    context 'when the session user cannot be resolved' do
      let(:sessions) { [claude_code_session('clls_01nobody', 'nobody@example.com')] }

      it 'records nothing' do
        expect { perform }.not_to change { Ai::Governance::Session.count }
      end

      it 'tracks the drop reason against the top-level group' do
        expect { perform }
          .to trigger_internal_events('drop_claude_code_session_no_gitlab_user')
          .with(namespace: group, category: 'InternalEventTracking')
          .and increment_usage_metrics('counts.count_total_drop_claude_code_session_no_gitlab_user')
      end
    end

    context 'when Anthropic returns no email for the session user' do
      let(:sessions) { [claude_code_session('clls_01deleted', nil)] }

      it 'tracks the no_anthropic_email drop reason' do
        expect { perform }
          .to trigger_internal_events('drop_claude_code_session_no_anthropic_email')
          .with(namespace: group, category: 'InternalEventTracking')
      end
    end

    context 'when recording a session fails' do
      let(:sessions) do
        [
          claude_code_session('clls_01broken', member.email).merge('created_at' => 'not a time'),
          claude_code_session('clls_01member', member.email)
        ]
      end

      it 'logs the failure and carries on with the rest of the page', :aggregate_failures do
        expect(Gitlab::AppJsonLogger).to receive(:warn).with(
          hash_including(
            Labkit::Fields::LOG_MESSAGE => 'Failed to record Anthropic session',
            'failure_reason' => :invalid_session,
            Labkit::Fields::GL_NAMESPACE_ID => group.id,
            'anthropic_session_id' => 'clls_01broken'
          )
        )

        expect { perform }.to change { Ai::Governance::Session.count }.by(1)
      end
    end

    describe 'transcript syncs' do
      let(:updated_at) { 1.day.ago.utc.iso8601 }
      let(:sessions) { [claude_code_session('clls_01member', member.email).merge('updated_at' => updated_at)] }

      context 'when the session has never been walked' do
        it 'enqueues a transcript sync for the recorded session' do
          expect(Ai::Compliance::Anthropic::SyncTranscriptWorker).to receive(:perform_async) do |*args|
            governance_session = Ai::Governance::Session.find_by!(external_xid: 'clls_01member')

            expect(args).to eq([integration.id, governance_session.id])
          end

          perform
        end

        it 'does not create a walk-state row' do
          expect { perform }.not_to change { Ai::Compliance::Anthropic::Session.count }
        end
      end

      context 'when the session was walked recently and has been quiet since' do
        before do
          governance_session = create(:ai_governance_session, :external, namespace: group, user: member,
            external_xid: 'clls_01member')
          create(:ai_compliance_anthropic_session, namespace: group, anthropic_integration: integration,
            ai_governance_session: governance_session, session_xid: 'clls_01member',
            message_watermark: 'clsm_1', updated_at: 30.minutes.ago)
        end

        it 'does not enqueue a transcript sync' do
          expect(Ai::Compliance::Anthropic::SyncTranscriptWorker).not_to receive(:perform_async)

          perform
        end
      end

      context 'when no session is recorded' do
        let(:sessions) do
          [
            claude_code_session('clls_01cowork', member.email, product_surface: 'cowork'),
            claude_code_session('clls_01nobody', 'nobody@example.com'),
            claude_code_session('clls_01broken', member.email).merge('created_at' => 'not a time')
          ]
        end

        it 'does not enqueue a transcript sync' do
          expect(Ai::Compliance::Anthropic::SyncTranscriptWorker).not_to receive(:perform_async)

          perform
        end
      end
    end

    context 'when the list has another page' do
      let(:next_page) { 'page_second' }

      it 'enqueues the next page with the same window' do
        expect(described_class).to receive(:perform_async).with(
          integration.id, 'page_second', { 'updated_at_gte' => window_start, 'walk_started_at' => walk_started_at }
        )

        perform
      end

      it 'logs the job id of the next page' do
        worker = described_class.new
        allow(described_class).to receive(:perform_async).and_return('next_page_jid')

        expect(worker).to receive(:log_extra_metadata_on_done).with(:next_page_jid, 'next_page_jid')

        worker.perform(integration.id, page_token, params)
      end

      it 'does not mark the integration as synced' do
        expect { perform }.not_to change { integration.reload.last_successful_sync_at }
      end

      it 'does not persist the page token on the integration' do
        expect { perform }.not_to change { integration.reload.list_cursor }
      end
    end

    context 'when reading a later page of a walk' do
      let(:page_token) { 'page_second' }
      let(:params) { { 'updated_at_gte' => '2026-07-01T00:00:00Z', 'walk_started_at' => '2026-07-01T01:00:00Z' } }
      let(:expected_query) { { 'updated_at.gte' => '2026-07-01T00:00:00Z', 'limit' => '500', 'page' => 'page_second' } }

      it 'asks for the window the walk started with' do
        integration.update!(last_successful_sync_at: 2.days.ago)

        perform

        expect(list_request).to have_been_requested.once
      end

      it 'marks the integration as synced at the time the walk started' do
        perform

        expect(integration.reload.last_successful_sync_at).to eq(Time.iso8601('2026-07-01T01:00:00Z'))
      end

      context 'when the list has another page' do
        let(:next_page) { 'page_third' }

        it 'passes the walk start to the next page' do
          expect(described_class).to receive(:perform_async)
            .with(integration.id, 'page_third', params)

          perform
        end
      end

      context 'when Anthropic returns the same page token again' do
        let(:next_page) { 'page_second' }

        it 'raises and counts a failure instead of looping on the same page', :aggregate_failures do
          expect(described_class).not_to receive(:perform_async)

          expect { perform }.to raise_error(Ai::Compliance::Anthropic::Client::RequestError, /does not advance/)
          expect(integration.reload).to have_attributes(enabled: true, consecutive_failure_count: 1)
        end
      end
    end

    context 'when the walk reaches the last page' do
      it 'marks the integration as synced and enqueues nothing', :aggregate_failures do
        expect(described_class).not_to receive(:perform_async)

        perform

        expect(integration.reload.last_successful_sync_at).to eq(Time.current)
      end

      it 'records the walk through the integration' do
        allow(Ai::Compliance::Anthropic::Integration).to receive(:find_by_id).and_return(integration)
        expect(integration).to receive(:record_sync_success!).with(walk_started_at).and_call_original

        perform
      end

      it 'resets the failure count and last error' do
        integration.update!(consecutive_failure_count: 3, last_error: 'Compliance API request failed')

        expect { perform }.to change { integration.reload.consecutive_failure_count }.from(3).to(0)
          .and change { integration.reload.last_error }.to(nil)
      end
    end

    context 'when the Compliance API call fails' do
      let(:error_status) { 500 }
      let(:error_body) { { error: { type: 'api_error', message: 'Internal error' } } }

      let!(:list_request) do
        stub_request(:get, sessions_url)
          .with(query: expected_query)
          .to_return(status: error_status, body: error_body.to_json, headers: { 'Content-Type' => 'application/json' })
      end

      before do
        allow_next_instance_of(Ai::Compliance::Anthropic::Client) do |client|
          allow(client).to receive(:sleep)
        end
      end

      shared_examples 'an integration disabled by the sync' do |reason|
        let(:request_id) { 'req_011disable' }

        let!(:list_request) do
          stub_request(:get, sessions_url)
            .with(query: expected_query)
            .to_return(
              status: error_status,
              body: error_body.to_json,
              headers: { 'Content-Type' => 'application/json', 'request-id' => request_id }
            )
        end

        it 'disables the integration without raising', :aggregate_failures do
          expect { perform }.not_to raise_error

          expect(integration.reload).to have_attributes(
            enabled: false,
            disabled_reason: reason.to_s,
            last_error: be_present,
            last_successful_sync_at: nil
          )
        end

        it 'logs the disable with the namespace' do
          allow(Gitlab::AppJsonLogger).to receive(:warn)

          perform

          expect(Gitlab::AppJsonLogger).to have_received(:warn).with(
            hash_including(
              Labkit::Fields::LOG_MESSAGE => 'Disabled Anthropic Compliance integration',
              'disabled_reason' => reason,
              Labkit::Fields::GL_NAMESPACE_ID => group.id,
              Labkit::Fields::ERROR_TYPE => start_with('Ai::Compliance::Anthropic::Client::'),
              'anthropic_request_id' => request_id
            )
          )
        end

        it 'logs the reason when the job is done' do
          worker = described_class.new
          allow(worker).to receive(:log_extra_metadata_on_done).and_call_original

          worker.perform(integration.id, page_token, params)

          expect(worker).to have_received(:log_extra_metadata_on_done).with(:disabled_reason, reason)
        end

        it 'records an audit event' do
          expect { perform }.to change { AuditEventReader.count }.by(1)
        end
      end

      shared_examples 'an error handled by the integration' do |method_name, *args|
        it "calls #{method_name} on the integration" do
          allow(Ai::Compliance::Anthropic::Integration).to receive(:find_by_id).and_return(integration)
          expect(integration).to receive(method_name).with(*args, be_present).and_call_original

          perform
        end
      end

      shared_examples 'an immediate disable' do
        it 'leaves the failure count unchanged' do
          integration.update!(consecutive_failure_count: 2)

          expect { perform }.not_to change { integration.reload.consecutive_failure_count }
        end
      end

      context 'when the key is rejected' do
        let(:error_status) { 401 }

        it_behaves_like 'an integration disabled by the sync', :invalid_key
        it_behaves_like 'an immediate disable'
        it_behaves_like 'an error handled by the integration', :disable_by_sync!, :invalid_key
      end

      context 'when local sessions are unavailable for the Claude organization' do
        let(:error_status) { 404 }
        let(:error_body) do
          { error: { type: 'not_found_error', message: Ai::Compliance::Anthropic::Client::LOCAL_SESSIONS_UNAVAILABLE } }
        end

        it_behaves_like 'an integration disabled by the sync', :local_sessions_unavailable
        it_behaves_like 'an immediate disable'
        it_behaves_like 'an error handled by the integration', :disable_by_sync!, :local_sessions_unavailable
      end

      context 'when the integration no longer passes validation' do
        let_it_be(:subgroup) { create(:group, parent: group) }
        let(:error_status) { 401 }

        before do
          integration.update_column(:namespace_id, subgroup.id)
        end

        it 'still disables the integration' do
          perform

          expect(integration.reload).to have_attributes(enabled: false, disabled_reason: 'invalid_key')
        end
      end

      context 'when an owner saves the integration while the request is in flight' do
        let!(:list_request) do
          stub_request(:get, sessions_url).with(query: expected_query).to_return do
            integration.update!(api_key: 'sk-ant-api01-new-key')

            { status: error_status, body: error_body.to_json, headers: { 'Content-Type' => 'application/json' } }
          end
        end

        context 'when the key is rejected' do
          let(:error_status) { 401 }

          it "keeps the owner's change and logs no disable", :aggregate_failures do
            allow(Gitlab::AppJsonLogger).to receive(:warn)

            expect { perform }.not_to change { AuditEventReader.count }

            expect(integration.reload).to have_attributes(enabled: true, disabled_reason: nil, last_error: nil)
            expect(Gitlab::AppJsonLogger).not_to have_received(:warn)
              .with(hash_including(Labkit::Fields::LOG_MESSAGE => 'Disabled Anthropic Compliance integration'))
          end
        end

        context 'when the request fails for another reason' do
          let(:error_status) { 400 }

          it 'does not count the failure', :aggregate_failures do
            expect { perform }.to raise_error(Ai::Compliance::Anthropic::Client::RequestError)

            expect(integration.reload).to have_attributes(consecutive_failure_count: 0, last_error: nil)
          end
        end
      end

      context 'when Anthropic rate limits the request' do
        let(:error_status) { 429 }

        it 'raises without counting a failure', :aggregate_failures do
          expect { perform }.to raise_error(Ai::Compliance::Anthropic::Client::RateLimitedError)

          expect(integration.reload).to have_attributes(enabled: true, consecutive_failure_count: 0, last_error: nil)
        end
      end

      context 'when Anthropic has an outage' do
        before do
          integration.update!(consecutive_failure_count: max_failures - 1)
        end

        it 'saves the error and raises without counting a failure', :aggregate_failures do
          expect { perform }.to raise_error(Ai::Compliance::Anthropic::Client::TransientError)

          expect(integration.reload).to have_attributes(
            enabled: true,
            consecutive_failure_count: max_failures - 1,
            last_error: be_present
          )
        end

        it 'saves the error through the integration' do
          allow(Ai::Compliance::Anthropic::Integration).to receive(:find_by_id).and_return(integration)
          expect(integration).to receive(:record_sync_outage!).with(be_present).and_call_original

          expect { perform }.to raise_error(Ai::Compliance::Anthropic::Client::TransientError)
        end

        context 'when the integration no longer passes validation' do
          before do
            integration.update_column(:namespace_id, create(:group, parent: group).id)
          end

          it 'still raises the Anthropic error' do
            expect { perform }.to raise_error(Ai::Compliance::Anthropic::Client::TransientError)
          end
        end

        context 'when the error message is longer than the column' do
          let(:error_body) { { error: { type: 'api_error', message: 'x' * 2000 } } }

          it 'truncates the last error to the column limit' do
            expect { perform }.to raise_error(Ai::Compliance::Anthropic::Client::TransientError)

            expect(integration.reload.last_error.length).to eq(Ai::Compliance::Anthropic::Integration::LAST_ERROR_MAX_LENGTH)
          end
        end
      end

      context 'when the request to Anthropic times out or cannot connect' do
        where(transport_error: [Net::ReadTimeout, Errno::ECONNREFUSED])

        with_them do
          let!(:list_request) do
            stub_request(:get, sessions_url).with(query: expected_query).to_raise(transport_error)
          end

          it 'saves the error and raises without counting a failure', :aggregate_failures do
            expect { perform }.to raise_error(Ai::Compliance::Anthropic::Client::TransientError)

            expect(integration.reload).to have_attributes(
              enabled: true,
              consecutive_failure_count: 0,
              last_error: include(transport_error.name)
            )
          end
        end
      end

      context 'when the request fails for another reason' do
        let(:error_status) { 400 }
        let(:error_body) { { error: { type: 'invalid_request_error', message: 'Invalid request' } } }

        it 'counts the failure through the integration' do
          allow(Ai::Compliance::Anthropic::Integration).to receive(:find_by_id).and_return(integration)
          expect(integration).to receive(:record_sync_failure!).with(be_present).and_call_original

          expect { perform }.to raise_error(Ai::Compliance::Anthropic::Client::RequestError)
        end

        it 'counts the failure and raises', :aggregate_failures do
          expect { perform }.to raise_error(Ai::Compliance::Anthropic::Client::Error)

          expect(integration.reload).to have_attributes(
            enabled: true,
            disabled_reason: nil,
            consecutive_failure_count: 1,
            last_error: be_present,
            last_successful_sync_at: nil
          )
        end

        context 'when the integration no longer passes validation' do
          before do
            integration.update_column(:namespace_id, create(:group, parent: group).id)
          end

          it 'counts the failure and raises the Anthropic error', :aggregate_failures do
            expect { perform }.to raise_error(Ai::Compliance::Anthropic::Client::RequestError)

            expect(integration.reload.consecutive_failure_count).to eq(1)
          end
        end

        context 'when the error message is longer than the column' do
          let(:error_body) { { error: { type: 'invalid_request_error', message: 'x' * 2000 } } }

          it 'truncates the last error to the column limit' do
            expect { perform }.to raise_error(Ai::Compliance::Anthropic::Client::RequestError)

            expect(integration.reload.last_error.length).to eq(Ai::Compliance::Anthropic::Integration::LAST_ERROR_MAX_LENGTH)
          end
        end

        context 'when the failure leaves the count one short of the threshold' do
          before do
            integration.update!(consecutive_failure_count: max_failures - 2)
          end

          it 'counts the failure and raises' do
            expect { perform }.to raise_error(Ai::Compliance::Anthropic::Client::Error)

            expect(integration.reload).to have_attributes(enabled: true, consecutive_failure_count: 4)
          end
        end

        context 'when the failure reaches the threshold' do
          before do
            integration.update!(consecutive_failure_count: max_failures - 1)
          end

          it_behaves_like 'an integration disabled by the sync', :repeated_failures

          it 'records the failure count' do
            perform

            expect(integration.reload.consecutive_failure_count).to eq(max_failures)
          end
        end
      end
    end

    shared_examples 'a walk that does not run' do
      it 'does not call the Compliance API' do
        perform

        expect(list_request).not_to have_been_requested
      end
    end

    context 'when the integration does not exist' do
      subject(:perform) { described_class.new.perform(non_existing_record_id) }

      it_behaves_like 'a walk that does not run'
    end

    context 'when the integration is disabled' do
      before do
        integration.update!(enabled: false)
      end

      it_behaves_like 'a walk that does not run'
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(claude_code_compliance_api_ingestion: false)
      end

      it_behaves_like 'a walk that does not run'
    end
  end
end
