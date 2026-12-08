# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IncidentManagement::PendingEscalations::ScheduleCheckCronWorker, feature_category: :incident_management do
  let(:worker) { described_class.new }

  let_it_be(:alert_escalation_1) { create(:incident_management_pending_alert_escalation, process_at: 5.minutes.ago) }
  let_it_be(:alert_escalation_2) { create(:incident_management_pending_alert_escalation, process_at: 2.days.ago) }
  let_it_be(:issue_escalation_1) { create(:incident_management_pending_issue_escalation, process_at: 2.days.ago) }
  let_it_be(:issue_escalation_2) { create(:incident_management_pending_issue_escalation, process_at: 2.days.ago) }
  let_it_be(:escalation_not_ready_to_process) { create(:incident_management_pending_alert_escalation) }

  describe '#perform' do
    subject { worker.perform }

    it 'schedules a job for each processable escalation within its organization context' do
      Sidekiq::Testing.fake! { subject }

      alert_jobs = IncidentManagement::PendingEscalations::AlertCheckWorker.jobs
      issue_jobs = IncidentManagement::PendingEscalations::IssueCheckWorker.jobs

      expect(alert_jobs.map { |job| job.values_at('args', 'meta.organization_id') }).to contain_exactly(
        [[alert_escalation_1.id], alert_escalation_1.project.organization_id],
        [[alert_escalation_2.id], alert_escalation_2.project.organization_id]
      )
      expect(issue_jobs.map { |job| job.values_at('args', 'meta.organization_id') }).to contain_exactly(
        [[issue_escalation_1.id], issue_escalation_1.project.organization_id],
        [[issue_escalation_2.id], issue_escalation_2.project.organization_id]
      )
    end
  end
end
