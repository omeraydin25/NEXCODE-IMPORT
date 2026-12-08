# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Factory trait associations', feature_category: :tooling do
  describe ':design_action' do
    it 'builds the version in the project of the design' do
      action = nil

      expect { action = create(:design_action) }.to change { Project.count }.by(1)
      expect(action.version.issue).to eq(action.design.issue)
    end
  end

  describe ':supply_chain_attestation' do
    it 'builds one project' do
      expect { create(:supply_chain_attestation) }.to change { Project.count }.by(1)
    end
  end

  describe ':work_item with :closed_as_duplicate' do
    it 'builds the duplicate in the group of a group level work item' do
      work_item = nil

      expect { work_item = create(:work_item, :group_level, :closed_as_duplicate) }.not_to change { Project.count }
      expect(work_item.duplicated_to.namespace).to eq(work_item.namespace)
    end
  end

  describe ':cluster' do
    [
      [:provided_by_user],
      [:providing_by_gcp],
      [:provided_by_gcp],
      [:provided_by_aws],
      [:provided_by_user, :rbac_disabled],
      [:provided_by_gcp, :cloud_run_enabled]
    ].each do |traits|
      it "builds one cluster in one project with #{traits.to_sentence}" do
        expect { create(:cluster, *traits) }
          .to change { Clusters::Cluster.count }.by(1)
          .and change { Project.count }.by(1)
      end
    end

    it 'builds the platform and the provider for the cluster' do
      cluster = create(:cluster, :provided_by_gcp)

      expect(cluster.reload).to have_attributes(
        platform_kubernetes: have_attributes(cluster: cluster, ca_cert: be_present),
        provider_gcp: have_attributes(cluster: cluster)
      )
    end

    it 'links a cluster with environments to one project' do
      cluster = nil

      expect { cluster = create(:cluster, :with_environments) }.to change { Project.count }.by(1)
      expect(cluster.reload.projects).to contain_exactly(cluster.project)
      expect(cluster.kubernetes_namespaces).to all(have_attributes(project: cluster.project))
    end

    it 'saves a group cluster with a provider' do
      expect { create(:cluster, :group, :provided_by_gcp) }
        .to change { Clusters::Cluster.count }.by(1)
        .and change { Group.count }.by(1)
        .and not_change { Project.count }
    end
  end

  describe ':event' do
    %i[for_issue for_work_item for_merge_request].each do |trait|
      it "builds the target of #{trait} in the project of the event" do
        event = nil

        expect { event = create(:event, trait) }.to change { Project.count }.by(1)
        expect(event.target.project).to eq(event.project)
      end
    end
  end

  describe 'traits and factories that build one project' do
    {
      ci_build: :report_results,
      ci_pipeline: :with_report_results,
      packages_dependency_link: :rubygems,
      conan_file_metadatum: :package_file,
      ci_resource: :retained,
      work_item: :closed_as_duplicate,
      ml_experiments: :with_model,
      note: :with_system_note_metadata,
      merge_request: :deployed_review_app
    }.each do |factory, trait|
      it "builds one project for #{factory} with #{trait}" do
        expect { create(factory, trait) }.to change { Project.count }.by(1)
      end
    end

    it 'builds one project for ml_models' do
      expect { create(:ml_models) }.to change { Project.count }.by(1)
    end

    it 'builds one project for track_mr_picking_note' do
      expect { create(:track_mr_picking_note) }.to change { Project.count }.by(1)
    end

    it 'builds the report result of a build in the project of the build' do
      build = create(:ci_build, :report_results)

      expect(build.report_results).to all(have_attributes(project: build.project))
    end

    it 'builds the duplicated work item in the project of the work item' do
      work_item = create(:work_item, :closed_as_duplicate)

      expect(work_item.duplicated_to.project).to eq(work_item.project)
    end
  end

  describe ':project' do
    %i[auto_devops auto_devops_disabled].each do |trait|
      it "builds the auto devops settings of #{trait} for the project" do
        project = nil

        expect { project = create(:project, trait) }.to change { Project.count }.by(1)
        expect(project.reload.auto_devops).to have_attributes(project: project, persisted?: true)
      end
    end
  end

  describe ':todo with :build_failed' do
    it 'builds the merge request in the project of the todo' do
      todo = nil

      expect { todo = create(:todo, :build_failed) }.to change { Project.count }.by(1)
      expect(todo.target.project).to eq(todo.project)
    end
  end

  describe ':deployment with :on_cluster' do
    it 'builds one deployment and one deployment cluster' do
      deployment = nil

      expect { deployment = create(:deployment, :on_cluster) }
        .to change { Deployment.count }.by(1)
        .and change { DeploymentCluster.count }.by(1)

      expect(deployment.reload.deployment_cluster).to have_attributes(deployment: deployment)
    end

    it 'builds the cluster in the project of the environment' do
      deployment = nil

      expect { deployment = create(:deployment, :on_cluster) }.to change { Project.count }.by(1)
      expect(deployment.cluster.projects).to contain_exactly(deployment.environment.project)
    end
  end

  describe ':deployment with :on_cluster_not_managed' do
    it 'builds the cluster in the project of the environment' do
      deployment = nil

      expect { deployment = create(:deployment, :on_cluster_not_managed) }.to change { Project.count }.by(1)
      expect(deployment.cluster.projects).to contain_exactly(deployment.environment.project)
    end
  end

  describe ':note with :with_review' do
    it 'builds the review in the project of the note' do
      note = nil

      expect { note = create(:note, :with_review) }.to change { Project.count }.by(1)
      expect(note.review.project).to eq(note.project)
    end

    it 'builds the review of a legacy diff note in the project of the note' do
      note = nil

      expect { note = create(:legacy_diff_note_on_merge_request, :with_review) }.to change { Project.count }.by(1)
      expect(note.review.project).to eq(note.project)
    end
  end
end
