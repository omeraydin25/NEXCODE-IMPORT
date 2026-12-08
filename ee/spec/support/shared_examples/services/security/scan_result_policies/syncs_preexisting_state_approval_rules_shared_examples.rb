# frozen_string_literal: true

# Triage services must re-evaluate pre-existing state approval policy rules.
# Host context defines `triaged_project` (the Project to re-evaluate) and
# `perform_triage` (a callable that performs the triage).
RSpec.shared_examples 'syncs pre-existing state approval policy rules on triage' do
  it 'schedules a project-wide pre-existing state policy re-evaluation' do
    expect(Security::ScanResultPolicies::SyncProjectPreexistingStatesApprovalRulesWorker).to receive(:perform_in).with(
      Security::ScanResultPolicies::SyncOnVulnerabilityStateChange::SYNC_POLICIES_DELAY,
      triaged_project.id
    )

    perform_triage
  end
end
