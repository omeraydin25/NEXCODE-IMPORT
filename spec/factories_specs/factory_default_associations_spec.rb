# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Factory default associations', feature_category: :tooling do
  row = FactoryDefaults::Row

  it_behaves_like 'factory default associations', [
    row.new(
      factory: :work_item, skip: :project, passed: { namespace: :group },
      expected: ->(group, _) { { namespace: group, project: nil } }
    ),
    row.new(
      factory: :work_item, skip: :project, passed: { namespace: :project_namespace },
      expected: ->(namespace, _) { { namespace: namespace, project: namespace.project } }
    )
  ]

  describe ':board_project_recent_visit' do
    it 'builds one project for board_project_recent_visit' do
      expect { create(:board_project_recent_visit) }.to change { Project.count }.by(1)
    end

    it 'builds the board in the visit project' do
      visit = create(:board_project_recent_visit)

      expect(visit.board.project).to eq(visit.project)
    end
  end

  describe ':ci_job_definition_instance' do
    it 'builds the job definition in the passed project', :aggregate_failures do
      project = create(:project)
      job = create(:ci_build, :without_job_definition, project: project)
      instance = nil

      expect do
        instance = create(:ci_job_definition_instance, project: project, job: job)
      end.not_to change { Project.count }

      expect(instance.job_definition.project).to eq(project)
    end
  end

  describe ':ci_job_input' do
    it 'builds one project for ci_job_input' do
      expect { create(:ci_job_input) }.to change { Project.count }.by(1)
    end

    it 'builds the job in the passed project', :aggregate_failures do
      project = create(:project)
      input = nil

      expect { input = create(:ci_job_input, project: project) }.not_to change { Project.count }

      expect(input.job.project).to eq(project)
    end
  end

  describe ':ci_job_runtime_environment' do
    it 'builds one project for ci_job_runtime_environment' do
      expect { create(:ci_job_runtime_environment) }.to change { Project.count }.by(1)
    end

    it 'builds the runtime environment in the build project' do
      job_runtime_environment = create(:ci_job_runtime_environment)

      expect(job_runtime_environment.runtime_environment.project).to eq(job_runtime_environment.build.project)
    end
  end

  describe ':ci_unit_test_failure' do
    it 'builds one project for ci_unit_test_failure' do
      expect { create(:ci_unit_test_failure) }.to change { Project.count }.by(1)
    end

    it 'builds the unit test in the build project' do
      failure = create(:ci_unit_test_failure)

      expect(failure.unit_test.project).to eq(failure.build.project)
    end
  end

  describe ':cluster_agent_migration' do
    it 'builds one project for cluster_agent_migration' do
      expect { create(:cluster_agent_migration) }.to change { Project.count }.by(1)
    end
  end

  describe ':deployment_cluster' do
    it 'builds one project for deployment_cluster' do
      expect { create(:deployment_cluster) }.to change { Project.count }.by(1)
    end

    it 'builds the cluster in the deployment project' do
      deployment_cluster = create(:deployment_cluster)

      expect(deployment_cluster.cluster.projects).to contain_exactly(deployment_cluster.deployment.environment.project)
    end
  end

  describe ':helm_file_metadatum' do
    it 'builds one project for helm_file_metadatum' do
      expect { create(:helm_file_metadatum) }.to change { Project.count }.by(1)
    end

    it 'uses the package file project' do
      metadatum = create(:helm_file_metadatum)

      expect(metadatum.project).to eq(metadatum.package_file.project)
    end
  end

  describe ':jira_import_state' do
    it 'builds one project for jira_import_state' do
      expect { create(:jira_import_state) }.to change { Project.count }.by(1)
    end

    it 'builds the label in the import project' do
      jira_import_state = create(:jira_import_state)

      expect(jira_import_state.label.project).to eq(jira_import_state.project)
    end
  end

  describe ':label_link' do
    it 'builds one project for label_link' do
      expect { create(:label_link) }.to change { Project.count }.by(1)
    end

    it 'builds the label in the issue project' do
      label_link = create(:label_link)

      expect(label_link.label.project).to eq(label_link.target.project)
    end

    it 'builds the label in the merge request project', :aggregate_failures do
      merge_request = create(:merge_request)
      label_link = nil

      expect { label_link = create(:label_link, target: merge_request) }.not_to change { Project.count }

      expect(label_link.label.project).to eq(merge_request.project)
    end
  end

  describe ':label_priority' do
    it 'builds one project for label_priority' do
      expect { create(:label_priority) }.to change { Project.count }.by(1)
    end

    it 'builds the label in the priority project' do
      label_priority = create(:label_priority)

      expect(label_priority.label.project).to eq(label_priority.project)
    end
  end

  describe ':list' do
    it 'builds one project for list' do
      expect { create(:list) }.to change { Project.count }.by(1)
    end

    it 'builds the label in the board project' do
      list = create(:list)

      expect(list.label.project).to eq(list.board.project)
    end
  end

  describe ':agent_activity_event' do
    it 'builds one project for agent_activity_event', :aggregate_failures do
      event = nil

      expect { event = create(:agent_activity_event) }.to change { Project.count }.by(1)
      expect(event.agent_token.agent).to eq(event.agent)
      expect(event.agent_project).to eq(event.agent.project)
    end
  end

  describe ':incident_management_timeline_event' do
    it 'builds one project for incident_management_timeline_event', :aggregate_failures do
      event = nil

      expect { event = create(:incident_management_timeline_event) }.to change { Project.count }.by(1)
      expect(event.incident.project).to eq(event.project)
      expect(event.promoted_from_note.project).to eq(event.project)
      expect(event.promoted_from_note.noteable).to eq(event.incident)
    end
  end

  describe ':incident_management_timeline_event_tag_link' do
    it 'builds one project for incident_management_timeline_event_tag_link', :aggregate_failures do
      link = nil

      expect { link = create(:incident_management_timeline_event_tag_link) }.to change { Project.count }.by(1)
      expect(link.timeline_event_tag.project).to eq(link.timeline_event.project)
    end
  end

  describe ':issue_link' do
    it 'builds one project for issue_link', :aggregate_failures do
      link = nil

      expect { link = create(:issue_link) }.to change { Project.count }.by(1)
      expect(link.target.project).to eq(link.source.project)
    end
  end

  describe ':issue_user_mention' do
    it 'builds one project for issue_user_mention', :aggregate_failures do
      mention = nil

      expect { mention = create(:issue_user_mention) }.to change { Project.count }.by(1)
      expect(mention.note.noteable).to eq(mention.issue)
      expect(mention.note.project).to eq(mention.issue.project)
    end
  end

  describe ':merge_request with :with_merged_metrics' do
    it 'builds the metrics pipeline in the merge request project' do
      merge_request = create(:merge_request, :with_merged_metrics)

      expect(merge_request.metrics.pipeline.project).to eq(merge_request.source_project)
    end
  end

  describe ':ml_model_version_metadata' do
    it 'builds one project for ml_model_version_metadata' do
      expect { create(:ml_model_version_metadata) }.to change { Project.count }.by(1)
    end

    it 'uses the model version project' do
      metadata = create(:ml_model_version_metadata)

      expect(metadata.project).to eq(metadata.model_version.project)
    end
  end

  describe ':subscription' do
    it 'builds one project for subscription' do
      expect { create(:subscription) }.to change { Project.count }.by(1)
    end

    it 'builds the issue in the subscription project' do
      subscription = create(:subscription)

      expect(subscription.subscribable.project).to eq(subscription.project)
    end

    it 'builds no project for a group label subscription', :aggregate_failures do
      subscription = nil

      expect { subscription = create(:subscription, :group_label) }.not_to change { Project.count }

      expect(subscription.project).to be_nil
    end
  end

  describe ':merge_request_generated_ref_commit' do
    it 'builds one project for merge_request_generated_ref_commit', :aggregate_failures do
      commit = nil

      expect { commit = create(:merge_request_generated_ref_commit) }.to change { Project.count }.by(1)
      expect(commit.project).to eq(commit.merge_request.target_project)
    end
  end

  describe ':merge_request_issue' do
    it 'builds one project for merge_request_issue', :aggregate_failures do
      link = nil

      expect { link = create(:merge_request_issue) }.to change { Project.count }.by(1)
      expect(link.issue.project).to eq(link.merge_request.target_project)
    end
  end

  describe ':project_event' do
    it 'builds one project for project_event', :aggregate_failures do
      event = nil

      expect { event = create(:project_event) }.to change { Project.count }.by(1)
      expect(event.target).to eq(event.project)
    end
  end

  describe ':project_imported_event' do
    it 'builds one project for project_imported_event', :aggregate_failures do
      event = nil

      expect { event = create(:project_imported_event) }.to change { Project.count }.by(1)
      expect(event.target).to eq(event.project)
    end
  end

  describe ':resource_label_event' do
    it 'builds one project for resource_label_event', :aggregate_failures do
      event = nil

      expect { event = create(:resource_label_event) }.to change { Project.count }.by(1)
      expect(event.label.project).to eq(event.issue.project)
    end

    it 'builds no project for resource_label_event with an issue', :aggregate_failures do
      issue = create(:issue)

      event = nil

      expect { event = create(:resource_label_event, issue: issue) }.not_to change { Project.count }
      expect(event.label.project).to eq(issue.project)
    end
  end

  describe ':resource_link_event' do
    it 'builds one project for resource_link_event', :aggregate_failures do
      event = nil

      expect { event = create(:resource_link_event) }.to change { Project.count }.by(1)
      expect(event.child_work_item.project).to eq(event.issue.project)
    end
  end

  describe ':resource_milestone_event' do
    it 'builds one project for resource_milestone_event', :aggregate_failures do
      event = nil

      expect { event = create(:resource_milestone_event) }.to change { Project.count }.by(1)
      expect(event.milestone.project).to eq(event.issue.project)
    end

    it 'builds no project for resource_milestone_event with a merge request', :aggregate_failures do
      merge_request = create(:merge_request)

      event = nil

      expect { event = create(:resource_milestone_event, merge_request: merge_request) }.not_to change { Project.count }
      expect(event.milestone.project).to eq(merge_request.target_project)
    end
  end

  describe ':review' do
    it 'builds one project for review', :aggregate_failures do
      review = nil

      expect { review = create(:review) }.to change { Project.count }.by(1)
      expect(review.project).to eq(review.merge_request.target_project)
    end
  end

  describe ':todo_review_link' do
    it 'builds one project for todo_review_link', :aggregate_failures do
      link = nil

      expect { link = create(:todo_review_link) }.to change { Project.count }.by(1)
      expect(link.review.project).to eq(link.todo.project)
      expect(link.review.merge_request.source_project).to eq(link.todo.project)
    end
  end

  describe ':work_item_link' do
    it 'builds one project for work_item_link', :aggregate_failures do
      link = nil

      expect { link = create(:work_item_link) }.to change { Project.count }.by(1)
      expect(link.target.project).to eq(link.source.project)
    end
  end

  describe ':tag_x509_signature' do
    it 'builds one project for tag_x509_signature' do
      expect { create(:tag_x509_signature) }.to change { Project.count }.by(1)
    end

    it 'builds the certificate in the signature project' do
      signature = create(:tag_x509_signature)

      expect(signature.x509_certificate.project).to eq(signature.project)
    end
  end

  describe ':x509_certificate' do
    it 'builds one project for x509_certificate' do
      expect { create(:x509_certificate) }.to change { Project.count }.by(1)
    end

    it 'builds the issuer in the certificate project' do
      certificate = create(:x509_certificate)

      expect(certificate.x509_issuer.project).to eq(certificate.project)
    end
  end

  describe ':x509_commit_signature' do
    it 'builds one project for x509_commit_signature' do
      expect { create(:x509_commit_signature) }.to change { Project.count }.by(1)
    end

    it 'builds the certificate and issuer in the signature project', :aggregate_failures do
      signature = create(:x509_commit_signature)

      expect(signature.x509_certificate.project).to eq(signature.project)
      expect(signature.x509_certificate.x509_issuer.project).to eq(signature.project)
    end
  end
end
