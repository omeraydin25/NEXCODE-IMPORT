# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::ExternalAgents::Sessions::ReopenService, feature_category: :software_composition_analysis do
  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user, developer_of: project) }

  let_it_be(:finished_at) { Time.utc(2026, 11, 10, 9, 30, 0) }
  let_it_be(:resumed_at) { finished_at + 2.hours }

  let_it_be_with_reload(:session) do
    create(:ai_governance_session, :external,
      namespace: project.project_namespace, project: project, user: user,
      source: :claude_code_glab, status: :finished, agent_type: 'claude-code',
      session_started_at: finished_at - 1.hour, session_finished_at: finished_at)
  end

  let(:event_times) { [resumed_at + 1.minute, resumed_at, finished_at - 1.minute] }

  subject(:execute) { described_class.new(session: session, event_times: event_times).execute }

  def expect_resume_recorded(at:)
    expect_next_instance_of(Ai::ExternalAgents::Sessions::AuditEventService,
      session: session, kind: :resumed, occurred_at: at) do |audit|
      expect(audit).to receive(:execute)
    end
  end

  def expect_no_resume_recorded
    expect(Ai::ExternalAgents::Sessions::AuditEventService).not_to receive(:new)
  end

  describe '#execute' do
    it 'reopens the session and records the resume at the earliest event after the end' do
      expect_resume_recorded(at: resumed_at)

      execute

      expect(session.reload).to have_attributes(status: 'running', session_finished_at: nil)
    end

    it 'logs the reopen with how long after the end the session resumed' do
      allow(Gitlab::AppLogger).to receive(:info)

      execute

      expect(Gitlab::AppLogger).to have_received(:info).with(
        message: 'Reopened an ended external agent session',
        session_id: session.id,
        Labkit::Fields::GL_PROJECT_ID => project.id,
        seconds_after_end: 2.hours.to_i
      )
    end

    context 'when the only event after the end is within the grace period' do
      let(:event_times) { [finished_at + 2.minutes] }

      it 'leaves the session ended' do
        expect_no_resume_recorded

        execute

        expect(session.reload).to be_finished
      end
    end

    context 'when events fall both within and past the grace period' do
      let(:event_times) { [finished_at + 1.minute, finished_at + 10.minutes] }

      it 'resumes at the first event past it' do
        expect_resume_recorded(at: finished_at + 10.minutes)

        execute

        expect(session.reload).to be_running
      end
    end

    context 'when an event time has fractions of a second' do
      let(:event_times) { [finished_at + 10.minutes + 0.7.seconds] }

      it 'resumes at the whole second the event is stored at' do
        expect_resume_recorded(at: finished_at + 10.minutes)

        execute
      end
    end

    context 'when an event is dated in the future' do
      let(:event_times) { [finished_at + 50.minutes] }

      it 'resumes now, after the end' do
        travel_to(finished_at + 20.minutes) do
          expect_resume_recorded(at: finished_at + 20.minutes)

          execute
        end
      end

      it 'leaves the session ended when now is still within the grace period' do
        travel_to(finished_at + 1.minute) do
          expect_no_resume_recorded

          execute
        end

        expect(session.reload).to be_finished
      end
    end

    context 'when the session failed' do
      before do
        session.update!(status: :failed)
      end

      it 'reopens the session' do
        expect_resume_recorded(at: resumed_at)

        execute

        expect(session.reload).to be_running
      end
    end

    context 'when every event occurred before the session ended' do
      let(:event_times) { [finished_at - 1.minute, finished_at] }

      it 'leaves the session ended' do
        expect_no_resume_recorded

        execute

        expect(session.reload).to have_attributes(status: 'finished', session_finished_at: finished_at)
      end
    end

    context 'when the batch has no events' do
      let(:event_times) { [] }

      it 'leaves the session ended' do
        expect_no_resume_recorded

        expect { execute }.not_to change { session.reload.status }
      end
    end

    context 'when the session has no end time' do
      before do
        session.update!(session_finished_at: nil)
      end

      it 'records nothing' do
        expect_no_resume_recorded

        expect { execute }.not_to change { session.reload.status }
      end
    end

    context 'when the session is running' do
      before do
        session.update!(status: :running, session_finished_at: nil)
      end

      it 'records nothing' do
        expect_no_resume_recorded

        expect { execute }.not_to change { session.reload.attributes }
      end
    end

    context 'when the session was stopped' do
      before do
        session.update!(status: :stopped)
      end

      it 'records nothing' do
        expect_no_resume_recorded

        expect { execute }.not_to change { session.reload.status }
      end
    end

    context 'when the session is a GitLab Duo Agent Platform session' do
      let_it_be(:workflow) { create(:duo_workflows_workflow, project: project, user: user) }
      let_it_be_with_reload(:session) do
        create(:ai_governance_session,
          namespace: project.project_namespace, project: project, user: user, workflow: workflow,
          source: :gitlab_duo, status: :finished, session_finished_at: finished_at)
      end

      it 'records nothing' do
        expect_no_resume_recorded

        expect { execute }.not_to change { session.reload.status }
      end
    end

    context 'when ai_agent_session_reopen is disabled' do
      before do
        stub_feature_flags(ai_agent_session_reopen: false)
      end

      it 'leaves the session ended' do
        expect_no_resume_recorded

        expect { execute }.not_to change { session.reload.status }
      end
    end

    context 'when ai_agent_session_reopen is enabled only for another project' do
      let_it_be(:other_project) { create(:project) }

      before do
        stub_feature_flags(ai_agent_session_reopen: other_project)
      end

      it 'leaves the session ended' do
        expect_no_resume_recorded

        expect { execute }.not_to change { session.reload.status }
      end
    end

    context 'when ai_agent_session_reopen is enabled only for the session project' do
      before do
        stub_feature_flags(ai_agent_session_reopen: project)
      end

      it 'reopens the session' do
        expect_resume_recorded(at: resumed_at)

        execute

        expect(session.reload).to be_running
      end
    end

    context 'when another batch reopened the session after it was loaded' do
      before do
        Ai::Governance::Session.find(session.id).update!(status: :running, session_finished_at: nil)
      end

      it 'records and logs no second resume' do
        expect_no_resume_recorded
        expect(Gitlab::AppLogger).not_to receive(:info)
          .with(hash_including(message: 'Reopened an ended external agent session'))

        execute
      end
    end

    context 'when the session ended again after it was loaded' do
      before do
        Ai::Governance::Session.find(session.id).update!(session_finished_at: resumed_at - 1.minute)
      end

      it 'records no resume for the end it did not see' do
        expect_no_resume_recorded

        execute

        expect(session.reload).to be_finished
      end
    end
  end
end
