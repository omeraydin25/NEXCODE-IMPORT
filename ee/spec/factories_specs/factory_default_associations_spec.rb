# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Factory default associations', feature_category: :tooling do
  row = FactoryDefaults::Row

  it_behaves_like 'factory default associations', [
    row.new(
      factory: :duo_workflows_workflow, skip: :project, passed: { namespace: :group },
      expected: ->(group, _) { { namespace: group, project: nil } }
    ),
    row.new(
      factory: :duo_workflows_checkpoint_write, skip: :project, passed: { workflow: :duo_workflows_workflow },
      expected: ->(workflow, _) { { workflow: workflow, project: workflow.project } }
    ),
    row.new(
      factory: :duo_workflows_checkpoint, skip: :project, passed: { workflow: :duo_workflows_workflow },
      expected: ->(workflow, _) { { workflow: workflow, project: workflow.project } }
    ),
    row.new(
      factory: :virtual_registries_packages_maven_upstream, skip: :group, passed: { group: :group },
      expected: ->(group, _) { { group: group, registries: contain_exactly(have_attributes(group: group)) } }
    ),
    row.new(
      factory: :virtual_registries_container_upstream, skip: :group, passed: { group: :group },
      expected: ->(group, _) { { group: group, registries: contain_exactly(have_attributes(group: group)) } }
    ),
    row.new(
      factory: :virtual_registries_packages_npm_upstream, skip: :group, passed: { group: :group },
      expected: ->(group, _) { { group: group, registries: contain_exactly(have_attributes(group: group)) } }
    ),
    row.new(
      factory: :sbom_occurrence, skip: :project, passed: { project: :project },
      expected: ->(project, _) { { project: project, pipeline: have_attributes(project: project) } }
    ),
    row.new(
      factory: :sbom_occurrence_ref, skip: :project, passed: { project: :project },
      expected: ->(project, _) { { project: project, pipeline: have_attributes(project: project) } }
    )
  ]

  describe ':board_label' do
    it 'builds one project for board_label' do
      expect { create(:board_label) }.to change { Project.count }.by(1)
    end

    it 'builds the label in the board project' do
      board_label = create(:board_label)

      expect(board_label.label.project).to eq(board_label.board.project)
    end
  end

  describe ':feature_flag_issue' do
    it 'builds one project for feature_flag_issue', :aggregate_failures do
      link = nil

      expect { link = create(:feature_flag_issue) }.to change { Project.count }.by(1)
      expect(link.issue.project).to eq(link.feature_flag.project)
    end
  end

  describe ':merge_request_requested_changes' do
    it 'builds one project for merge_request_requested_changes', :aggregate_failures do
      requested_change = nil

      expect { requested_change = create(:merge_request_requested_changes) }.to change { Project.count }.by(1)
      expect(requested_change.project).to eq(requested_change.merge_request.target_project)
    end
  end

  describe ':note_duo_metadata' do
    it 'builds one project for note_duo_metadata', :aggregate_failures do
      metadata = nil

      expect { metadata = create(:note_duo_metadata) }.to change { Project.count }.by(1)
      expect(metadata.workflow.project).to eq(metadata.note.project)
    end
  end

  describe ':scan_result_policy_violation' do
    it 'builds the policy read in the violation project' do
      project = create(:project)

      violation = create(:scan_result_policy_violation, project: project)

      expect(violation.scan_result_policy_read.project).to eq(project)
    end
  end

  describe ':vulnerability with :with_finding_risk_score' do
    it 'builds one unsaved finding with an unsaved risk score' do
      vulnerability = build(:vulnerability, :with_finding_risk_score)

      expect(vulnerability.findings).to contain_exactly(
        have_attributes(persisted?: false, finding_risk_score: have_attributes(persisted?: false))
      )
    end

    it 'keeps the risk score when created' do
      vulnerability = create(:vulnerability, :with_finding_risk_score)

      expect(vulnerability.reload.findings).to contain_exactly(
        have_attributes(finding_risk_score: have_attributes(persisted?: true, risk_score: be_a(Float)))
      )
    end
  end

  describe ':project with :with_multiple_compliance_frameworks' do
    it 'builds the settings without saving them' do
      project = build(:project, :with_multiple_compliance_frameworks)

      expect(project.compliance_framework_settings.size).to eq(2)
      expect(project.compliance_framework_settings).to all(have_attributes(persisted?: false))
    end
  end

  it 'builds one project for epic_issue' do
    expect { create(:epic_issue) }.to change { Project.count }.by(1)
  end

  it 'builds one project for software_license_policy' do
    expect { create(:software_license_policy) }.to change { Project.count }.by(1)
  end

  it 'builds one project for workspace' do
    expect { create(:workspace) }.to change { Project.count }.by(1)
  end

  describe ':approval_merge_request_rule_source' do
    it 'builds one project for approval_merge_request_rule_source', :aggregate_failures do
      source = nil

      expect { source = create(:approval_merge_request_rule_source) }.to change { Project.count }.by(1)
      expect(source.approval_project_rule.project).to eq(source.approval_merge_request_rule.project)
    end
  end

  describe ':approval_policy_merge_request_bypass_event' do
    it 'builds the merge request project and the policy projects for approval_policy_merge_request_bypass_event',
      :aggregate_failures do
      event = nil

      expect { event = create(:approval_policy_merge_request_bypass_event) }.to change { Project.count }.by(3)
      expect(event.project).to eq(event.merge_request.project)
    end
  end

  describe ':approval_project_rules_protected_branch' do
    it 'builds one project for approval_project_rules_protected_branch', :aggregate_failures do
      record = nil

      expect { record = create(:approval_project_rules_protected_branch) }.to change { Project.count }.by(1)
      expect(record.protected_branch.project).to eq(record.approval_project_rule.project)
    end
  end

  describe ':dependency_firewall_activity_stat' do
    it 'builds the policy projects for dependency_firewall_activity_stat', :aggregate_failures do
      stat = nil

      expect { stat = create(:dependency_firewall_activity_stat) }.to change { Project.count }.by(2)
      expect(stat.project).to eq(
        stat.dependency_firewall_policy_rule.security_policy.security_orchestration_policy_configuration.project
      )
    end

    it 'builds one project for the allowed dependency_firewall_activity_stat' do
      expect { create(:dependency_firewall_activity_stat, :allowed) }.to change { Project.count }.by(1)
    end
  end

  describe ':external_status_checks_protected_branch' do
    it 'builds one project for external_status_checks_protected_branch', :aggregate_failures do
      record = nil

      expect { record = create(:external_status_checks_protected_branch) }.to change { Project.count }.by(1)
      expect(record.protected_branch.project).to eq(record.external_status_check.project)
    end
  end

  describe ':policy_dismissal' do
    it 'builds the merge request project and the policy projects for policy_dismissal', :aggregate_failures do
      dismissal = nil

      expect { dismissal = create(:policy_dismissal) }.to change { Project.count }.by(3)
      expect(dismissal.project).to eq(dismissal.merge_request.project)
    end
  end

  describe ':scan_result_policy_read' do
    it 'builds the policy projects and no extra project for scan_result_policy_read', :aggregate_failures do
      read = nil

      expect { read = create(:scan_result_policy_read) }.to change { Project.count }.by(2)
      expect(read.project).to eq(read.security_orchestration_policy_configuration.project)
    end
  end

  describe ':scan_result_policy_violation without a project' do
    it 'builds the merge request project and the policy projects for scan_result_policy_violation',
      :aggregate_failures do
      violation = nil

      expect { violation = create(:scan_result_policy_violation) }.to change { Project.count }.by(3)
      expect(violation.project).to eq(violation.merge_request.project)
    end
  end

  describe ':scan_result_policy_violation_detail' do
    it 'builds the merge request project and the policy projects for scan_result_policy_violation_detail',
      :aggregate_failures do
      detail = nil

      expect { detail = create(:scan_result_policy_violation_detail) }.to change { Project.count }.by(3)
      expect(detail.project).to eq(detail.violation.project)
    end
  end

  describe ':security_pipeline_execution_policy_test_run' do
    it 'builds the policy projects for security_pipeline_execution_policy_test_run', :aggregate_failures do
      test_run = nil

      expect { test_run = create(:security_pipeline_execution_policy_test_run) }.to change { Project.count }.by(2)
      expect(test_run.project).to eq(test_run.security_policy.security_orchestration_policy_configuration.project)
      expect(test_run.pipeline.project).to eq(test_run.project)
    end
  end

  describe ':security_pipeline_execution_project_schedule' do
    it 'builds the policy projects for security_pipeline_execution_project_schedule', :aggregate_failures do
      schedule = nil

      expect { schedule = create(:security_pipeline_execution_project_schedule) }.to change { Project.count }.by(2)
      expect(schedule.project).to eq(schedule.security_policy.security_orchestration_policy_configuration.project)
    end
  end

  describe ':security_policy_schedule_pipeline' do
    it 'builds the policy projects for security_policy_schedule_pipeline', :aggregate_failures do
      record = nil

      expect { record = create(:security_policy_schedule_pipeline) }.to change { Project.count }.by(2)
      expect(record.project).to eq(record.security_policy.security_orchestration_policy_configuration.project)
      expect(record.pipeline.project).to eq(record.project)
    end
  end

  describe ':security_scan_execution_project_schedule' do
    it 'builds the schedule project and the policy projects for security_scan_execution_project_schedule',
      :aggregate_failures do
      schedule = nil

      expect { schedule = create(:security_scan_execution_project_schedule) }.to change { Project.count }.by(3)
      expect(schedule.policy_rule_schedule.security_orchestration_policy_configuration)
        .to eq(schedule.security_policy.security_orchestration_policy_configuration)
    end
  end

  describe ':duo_workflows_workflow_workflow' do
    it 'builds one project for duo_workflows_workflow_workflow', :aggregate_failures do
      workflow_link = nil

      expect { workflow_link = create(:duo_workflows_workflow_workflow) }.to change { Project.count }.by(1)
      expect(workflow_link.linked_workflow.project).to eq(workflow_link.workflow.project)
    end
  end

  describe ':duo_workflows_workload' do
    it 'builds one project for duo_workflows_workload', :aggregate_failures do
      workflows_workload = nil

      expect { workflows_workload = create(:duo_workflows_workload) }.to change { Project.count }.by(1)
      expect(workflows_workload.workload.project).to eq(workflows_workload.workflow.project)
      expect(workflows_workload.workload.pipeline.project).to eq(workflows_workload.workflow.project)
    end
  end

  describe ':virtual_registries_packages_maven_cache_local_entry' do
    it 'builds one project for virtual_registries_packages_maven_cache_local_entry', :aggregate_failures do
      entry = nil

      expect { entry = create(:virtual_registries_packages_maven_cache_local_entry) }.to change { Project.count }.by(1)
      expect(entry.package_file.project).to eq(entry.upstream.local_project)
    end
  end

  describe ':virtual_registries_packages_npm_cache_local_entry' do
    it 'builds one project for virtual_registries_packages_npm_cache_local_entry', :aggregate_failures do
      entry = nil

      expect { entry = create(:virtual_registries_packages_npm_cache_local_entry) }.to change { Project.count }.by(1)
      expect(entry.upstream.url).to eq(entry.package_file.project.to_global_id.to_s)
    end
  end

  describe ':dast_profile_schedule' do
    it 'builds one project for dast_profile_schedule' do
      expect { create(:dast_profile_schedule) }.to change { Project.count }.by(1)
    end

    it 'builds the profile in the schedule project', :aggregate_failures do
      schedule = create(:dast_profile_schedule)

      expect(schedule.dast_profile.project).to eq(schedule.project)
    end
  end

  describe ':sbom_graph_path' do
    it 'builds one project for sbom_graph_path' do
      expect { create(:sbom_graph_path) }.to change { Project.count }.by(1)
    end

    it 'builds the occurrences in the path project', :aggregate_failures do
      path = create(:sbom_graph_path)

      expect(path.ancestor.project).to eq(path.project)
      expect(path.descendant.project).to eq(path.project)
    end

    it 'builds the occurrences in a passed project', :aggregate_failures do
      project = create(:project)

      path = create(:sbom_graph_path, project: project)

      expect(path.ancestor.project).to eq(project)
      expect(path.descendant.project).to eq(project)
    end
  end

  describe ':sbom_occurrences_vulnerability' do
    it 'builds one project for sbom_occurrences_vulnerability' do
      expect { create(:sbom_occurrences_vulnerability) }.to change { Project.count }.by(1)
    end

    it 'builds the vulnerability in the occurrence project' do
      record = create(:sbom_occurrences_vulnerability)

      expect(record.vulnerability.project).to eq(record.occurrence.project)
    end
  end

  describe ':vulnerabilities_finding_identifier' do
    it 'builds one project for vulnerabilities_finding_identifier' do
      expect { create(:vulnerabilities_finding_identifier) }.to change { Project.count }.by(1)
    end

    it 'builds the identifier in the finding project' do
      record = create(:vulnerabilities_finding_identifier)

      expect(record.identifier.project).to eq(record.finding.project)
    end
  end

  describe ':vulnerabilities_issue_link' do
    it 'builds one project for vulnerabilities_issue_link' do
      expect { create(:vulnerabilities_issue_link) }.to change { Project.count }.by(1)
    end

    it 'builds the issue in the vulnerability project' do
      link = create(:vulnerabilities_issue_link)

      expect(link.issue.project).to eq(link.vulnerability.project)
    end

    it 'builds no extra project for vulnerabilities_issue_link with a passed project' do
      project = create(:project)

      expect { create(:vulnerabilities_issue_link, project: project) }.not_to change { Project.count }
    end

    it 'builds the records in a passed project', :aggregate_failures do
      project = create(:project)

      link = create(:vulnerabilities_issue_link, project: project)

      expect(link.vulnerability.project).to eq(project)
      expect(link.issue.project).to eq(project)
    end
  end

  describe ':vulnerabilities_merge_request_link' do
    it 'builds one project for vulnerabilities_merge_request_link' do
      expect { create(:vulnerabilities_merge_request_link) }.to change { Project.count }.by(1)
    end

    it 'builds the vulnerability in the merge request target project' do
      link = create(:vulnerabilities_merge_request_link)

      expect(link.vulnerability.project).to eq(link.merge_request.target_project)
    end
  end

  describe ':vulnerability_finding_remediation' do
    it 'builds one project for vulnerability_finding_remediation' do
      expect { create(:vulnerability_finding_remediation) }.to change { Project.count }.by(1)
    end

    it 'builds the remediation in the finding project' do
      record = create(:vulnerability_finding_remediation)

      expect(record.remediation.project).to eq(record.finding.project)
    end
  end

  describe ':vulnerability_triggered_workflow' do
    it 'builds one project for vulnerability_triggered_workflow' do
      expect { create(:vulnerability_triggered_workflow) }.to change { Project.count }.by(1)
    end

    it 'builds the workflow in the finding project' do
      record = create(:vulnerability_triggered_workflow)

      expect(record.workflow.project).to eq(record.vulnerability_occurrence.project)
    end
  end

  describe ':vulnerability_user_mention' do
    it 'builds one project for vulnerability_user_mention' do
      expect { create(:vulnerability_user_mention) }.to change { Project.count }.by(1)
    end

    it 'builds the note on the vulnerability in its project', :aggregate_failures do
      mention = create(:vulnerability_user_mention)

      expect(mention.note.noteable).to eq(mention.vulnerability)
      expect(mention.note.project).to eq(mention.vulnerability.project)
    end
  end
end
