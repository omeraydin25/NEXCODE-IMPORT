# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::ExternalAgents::Sessions::AuditEventService, feature_category: :software_composition_analysis do
  let_it_be_with_reload(:project) { create(:project) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:identity) do
    create(:ai_agent_identity, user: user, project: project, agent_type: 'claude-code',
      machine_fingerprint: 'a' * 64)
  end

  let_it_be(:started_at) { Time.utc(2026, 11, 10, 9, 0, 0) }
  let_it_be(:finished_at) { Time.utc(2026, 11, 10, 9, 30, 0) }

  let_it_be_with_reload(:session) do
    create(:ai_governance_session, :external,
      namespace: project.project_namespace, project: project, user: user,
      source: :claude_code_glab, status: :finished, agent_type: 'claude-code', agent_identity: identity,
      agent_version: '2.1.319', glab_version: '1.129.0', sync_type: :hook,
      session_started_at: started_at, session_finished_at: finished_at)
  end

  before do
    project.project_setting.update!(ai_audit_events_storage_enabled: true)
  end

  def enqueued_event(kind, occurred_at: nil)
    enqueued = nil
    allow(Ai::DuoWorkflows::ProcessAuditEventsWorker).to receive(:perform_async) { |events| enqueued = events }

    described_class.new(session: session, kind: kind, occurred_at: occurred_at).execute

    enqueued&.sole
  end

  describe '#execute' do
    it 'records the session start with the session context' do
      event = enqueued_event(:started)

      expect(event).to include(
        'event_name' => 'ai_agent_session_started',
        'created_at' => started_at.iso8601(6),
        'author_id' => user.id,
        'ai_governance_session_id' => session.id,
        'project_id' => project.id,
        'namespace_id' => nil
      )
      expect(event['details']).to eq(
        'agent_name' => 'claude-code',
        'agent_version' => '2.1.319',
        'glab_version' => '1.129.0',
        'sync_type' => 'hook',
        'agent_identity_id' => identity.id
      )
    end

    it 'records the session end with its status' do
      event = enqueued_event(:ended)

      expect(event).to include('event_name' => 'ai_agent_session_ended', 'created_at' => finished_at.iso8601(6))
      expect(event['details']).to include('status' => 'finished', 'agent_version' => '2.1.319')
    end

    it 'gives each event an id that a retry repeats' do
      started_ids = Array.new(2) { enqueued_event(:started)['cloud_event_id'] }

      expect(started_ids.uniq.size).to eq(1)
      expect(enqueued_event(:ended)['cloud_event_id']).not_to eq(started_ids.first)
    end

    it 'records the session resume at the given time, without a status' do
      resumed_at = finished_at + 2.hours

      event = enqueued_event(:resumed, occurred_at: resumed_at)

      expect(event).to include('event_name' => 'ai_agent_session_resumed', 'created_at' => resumed_at.iso8601(6))
      expect(event['details']).to include('agent_version' => '2.1.319')
      expect(event['details']).not_to have_key('status')
    end

    it 'gives each end and resume of a reopened session its own id' do
      first_end = enqueued_event(:ended)
      first_resume = enqueued_event(:resumed, occurred_at: finished_at + 1.hour)
      session.session_finished_at = finished_at + 2.hours
      second_end = enqueued_event(:ended)
      second_resume = enqueued_event(:resumed, occurred_at: finished_at + 3.hours)

      ids = [first_end, first_resume, second_end, second_resume].pluck('cloud_event_id')

      expect(ids.uniq.size).to eq(4)
    end

    it 'records the IP of the request', :request_store do
      allow(Gitlab::RequestContext.instance).to receive(:client_ip).and_return('192.0.2.10')

      event = enqueued_event(:started)

      expect(event['ip_address']).to eq('192.0.2.10')
      expect(event['details']['ip_address']).to eq('192.0.2.10')
    end

    it 'stores the event', :sidekiq_inline do
      described_class.new(session: session, kind: :started).execute

      expect(AuditEvents::AiAuditEvent.for_ai_governance_session(session.id).count).to eq(1)
    end

    it 'enqueues attributes the worker can rebuild into a valid event' do
      event = AuditEvents::AiAuditEvent.new(enqueued_event(:started))

      expect(event).to be_valid
    end

    context 'when AI audit events are streamed but not stored' do
      before do
        project.project_setting.update!(ai_audit_events_storage_enabled: false)
        allow(AuditEvents::AiAuditEvents::Settings).to receive(:streaming_enabled?)
          .with(project.organization).and_return(true)
      end

      it 'records the event' do
        expect(enqueued_event(:started)).to include('event_name' => 'ai_agent_session_started')
      end
    end

    context 'when the event cannot be enqueued' do
      let(:error) { RuntimeError.new('Redis is unavailable') }

      before do
        allow(Ai::DuoWorkflows::ProcessAuditEventsWorker).to receive(:perform_async).and_raise(error)
      end

      it 'tracks the error instead of raising it in production' do
        expect(Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)
          .with(error, ai_governance_session_id: session.id, kind: :started)

        expect { described_class.new(session: session, kind: :started).execute }.not_to raise_error
      end
    end

    context 'when AI audit events are neither stored nor streamed' do
      before do
        project.project_setting.update!(ai_audit_events_storage_enabled: false)
      end

      it 'enqueues nothing' do
        expect(Ai::DuoWorkflows::ProcessAuditEventsWorker).not_to receive(:perform_async)

        described_class.new(session: session, kind: :started).execute
      end
    end
  end

  it 'rejects an unknown kind' do
    expect { described_class.new(session: session, kind: :paused) }.to raise_error(ArgumentError, /paused/)
  end

  it 'rejects a resume without a time' do
    expect { described_class.new(session: session, kind: :resumed) }.to raise_error(ArgumentError, /occurred_at/)
  end
end
