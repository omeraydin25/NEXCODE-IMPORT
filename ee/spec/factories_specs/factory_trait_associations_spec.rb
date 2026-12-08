# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Factory trait associations', feature_category: :tooling do
  describe 'factories that build one project' do
    it 'builds one project for security_finding_enrichment' do
      expect { create(:security_finding_enrichment) }.to change { Project.count }.by(1)
    end

    it 'builds one project for vulnerability_detection_transition' do
      expect { create(:vulnerability_detection_transition) }.to change { Project.count }.by(1)
    end

    it 'builds one project for sbom_scan' do
      expect { create(:sbom_scan) }.to change { Project.count }.by(1)
    end

    it 'builds one project for merge_train_car' do
      expect { create(:merge_train_car) }.to change { Project.count }.by(1)
    end

    it 'builds one project for project_compliance_violation' do
      expect { create(:project_compliance_violation) }.to change { Project.count }.by(1)
    end

    it 'builds one project for status_check_response' do
      expect { create(:status_check_response) }.to change { Project.count }.by(1)
    end

    it 'builds one project for vulnerability_archived_record' do
      expect { create(:vulnerability_archived_record) }.to change { Project.count }.by(1)
    end

    it 'builds one project for geo_supply_chain_attestation_state' do
      expect { create(:geo_supply_chain_attestation_state) }.to change { Project.count }.by(1)
    end

    it 'builds one project for geo_design_management_action_upload' do
      expect { create(:geo_design_management_action_upload) }.to change { Project.count }.by(1)
    end

    it 'builds the finding of an enrichment in the project of the enrichment' do
      enrichment = create(:security_finding_enrichment)

      expect(Security::Finding.find_by(uuid: enrichment.finding_uuid).project_id).to eq(enrichment.project_id)
    end

    it 'builds the pipeline of a merge train car in the project of the merge request' do
      car = create(:merge_train_car)

      expect(car.pipeline.project).to eq(car.merge_request.target_project)
    end
  end

  describe ':ee_cluster_agent with :with_existing_workspaces_agent_config' do
    it 'builds the workspaces agent config for the agent' do
      agent = nil

      expect { agent = create(:ee_cluster_agent, :with_existing_workspaces_agent_config) }
        .to change { Clusters::Agent.count }.by(1)
        .and change { Project.count }.by(1)

      expect(agent.reload.unversioned_latest_workspaces_agent_config).to have_attributes(agent: agent)
    end
  end

  describe ':test_report' do
    it 'builds the build in the project of the requirement', :aggregate_failures do
      test_report = nil

      expect { test_report = create(:test_report) }.to change { Project.count }.by(1)
      expect(test_report.build.project).to eq(test_report.requirement_issue.project)
    end
  end

  describe ':work_item with requirement statuses' do
    %i[satisfied_status failed_status].each do |trait|
      it "builds one project for #{trait}" do
        expect { create(:work_item, trait) }.to change { Project.count }.by(1)
      end
    end
  end

  describe ':todo with :duo_workflow_input_required' do
    it 'builds the workflow in the project of the todo' do
      expect { create(:todo, :duo_workflow_input_required) }.to change { Project.count }.by(1)
    end
  end

  describe ':issue with :with_sla' do
    it 'builds the SLA for the issue', :aggregate_failures do
      issue = nil

      expect { issue = create(:issue, :with_sla) }.to change { Project.count }.by(1)
      expect(issue.issuable_sla).to have_attributes(issue: issue, persisted?: true)
    end
  end

  describe 'security records' do
    it 'builds one project for security_finding' do
      expect { create(:security_finding) }.to change { Project.count }.by(1)
    end

    {
      sbom_occurrence: :with_vulnerabilities,
      vulnerabilities_flag: :with_workflow,
      security_scan: :with_findings
    }.each do |factory, trait|
      it "builds one project for #{factory} with #{trait}" do
        expect { create(factory, trait) }.to change { Project.count }.by(1)
      end
    end

    it 'builds the vulnerability of an enrichment in the project of the enrichment' do
      enrichment = create(:security_finding_enrichment, :with_vulnerability)

      expect(enrichment.vulnerability.project).to eq(enrichment.project)
    end

    it 'builds the management project for a project with a policy configuration' do
      expect { create(:project, :with_security_orchestration_policy_configuration) }
        .to change { Project.count }.by(2)
    end

    it 'builds the management project for a namespace with a policy configuration' do
      expect { create(:namespace, :with_security_orchestration_policy_configuration) }
        .to change { Project.count }.by(1)
    end
  end

  describe ':finding_map' do
    it 'builds one project for each finding map factory', :aggregate_failures do
      expect { create(:finding_map) }.to change { Project.count }.by(1)
      expect { create(:finding_map, :new_record) }.to change { Project.count }.by(1)
      expect { create(:vs_finding_map) }.to change { Project.count }.by(1)
    end

    it 'builds no project when a pipeline is given' do
      pipeline = create(:ci_pipeline)

      expect { create(:finding_map, :new_record, pipeline: pipeline) }.not_to change { Project.count }
    end

    it 'builds the records of a finding map in the project of the pipeline', :aggregate_failures do
      finding_map = create(:finding_map, :new_record)
      project = finding_map.pipeline.project

      expect(finding_map.tracked_context.project).to eq(project)
      expect(finding_map.security_finding.project_id).to eq(project.id)
      expect(finding_map.security_finding.scanner.project).to eq(project)
    end
  end
end
