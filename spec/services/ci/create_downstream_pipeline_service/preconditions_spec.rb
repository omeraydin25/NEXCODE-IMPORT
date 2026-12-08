# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::CreateDownstreamPipelineService, '#execute', feature_category: :continuous_integration do
  include Ci::PipelineVariableHelpers

  # Using let_it_be on user and projects for these specs can cause
  # spec-ordering failures due to the project-based permissions
  # associating them. They should be recreated every time.
  let(:user) { create(:user) }
  let(:upstream_project) { create(:project, :repository, developers: user) }
  let(:downstream_project) { create(:project, :repository) }

  let!(:upstream_pipeline) do
    create(:ci_pipeline, :created, project: upstream_project)
  end

  let(:trigger) do
    {
      trigger: {
        project: downstream_project.full_path,
        branch: 'feature'
      }
    }
  end

  let(:yaml_variables) { nil }

  let(:bridge) do
    create(
      :ci_bridge,
      status: :pending,
      user: user,
      options: trigger,
      pipeline: upstream_pipeline,
      yaml_variables: yaml_variables
    )
  end

  let(:service) { described_class.new(upstream_project, user) }
  let(:pipeline) { subject.payload }

  subject { service.execute(bridge) }

  context 'when downstream project has not been found' do
    let(:trigger) do
      { trigger: { project: 'unknown/project' } }
    end

    it 'does not create a pipeline' do
      expect { subject }
        .not_to change { Ci::Pipeline.count }
      expect(subject).to be_error
      expect(subject.message).to eq("Pre-conditions not met")
    end

    it 'changes pipeline bridge job status to failed' do
      subject

      expect(bridge.reload).to be_failed
      expect(bridge.failure_reason)
        .to eq 'downstream_bridge_project_not_found'
    end
  end

  context 'when user can not access downstream project' do
    it 'does not create a new pipeline' do
      expect { subject }
        .not_to change { Ci::Pipeline.count }
      expect(subject).to be_error
      expect(subject.message).to eq("Pre-conditions not met")
    end

    it 'changes status of the bridge build to failed' do
      subject

      expect(bridge.reload).to be_failed
      expect(bridge.failure_reason)
        .to eq 'downstream_bridge_project_not_found'
    end
  end

  context 'when user does not have access to create pipeline' do
    before do
      downstream_project.add_guest(user)
    end

    it 'does not create a new pipeline' do
      expect { subject }
        .not_to change { Ci::Pipeline.count }
      expect(subject).to be_error
      expect(subject.message).to eq("Pre-conditions not met")
    end

    it 'changes status of the bridge build to failed' do
      subject

      expect(bridge.reload).to be_failed
      expect(bridge.failure_reason).to eq 'insufficient_bridge_permissions'
    end
  end

  context 'when downstream pipeline creation fails with unexpected errors', :aggregate_failures do
    before do
      downstream_project.add_developer(user)

      allow(::Ci::CreatePipelineService).to receive(:new)
        .and_raise(RuntimeError, 'undefined failure')
    end

    it 'drops the bridge without creating a pipeline' do
      expect { subject }
        .to raise_error(RuntimeError, /undefined failure/)
        .and not_change { Ci::Pipeline.count }

      expect(bridge.reload).to be_failed
      expect(bridge.failure_reason).to eq('data_integrity_failure')
    end
  end

  context 'when the pipeline variables file is missing from storage', :aggregate_failures do
    before do
      downstream_project.add_developer(user)

      create_or_replace_pipeline_variables(upstream_pipeline, key: 'PIPELINE_VARIABLE', value: 'my-value')
      upstream_pipeline.pipeline_artifacts_pipeline_variables.file.remove!
      upstream_pipeline.clear_memoization(:variables)
    end

    it 'drops the bridge without creating a pipeline' do
      expect { subject }.not_to change { Ci::Pipeline.count }

      expect(subject).to be_error
      expect(subject.message).to eq('Pipeline variables file is missing')
      expect(bridge.reload).to be_failed
      expect(bridge.failure_reason).to eq('pipeline_variables_file_missing')
    end
  end

  context 'when bridge is already running but has no downstream pipeline' do
    let(:bridge) do
      create(
        :ci_bridge,
        status: :running,
        user: user,
        options: trigger,
        pipeline: upstream_pipeline
      )
    end

    before do
      downstream_project.add_developer(user)
      stub_ci_pipeline_yaml_file(YAML.dump(rspec: { script: 'rspec' }))
    end

    it 'creates a downstream pipeline without attempting to transition the bridge' do
      expect(bridge).not_to receive(:run)
      expect { subject }.to change { Ci::Pipeline.count }.by(1)
      expect(subject).to be_success
    end

    it 'creates the downstream pipeline successfully' do
      expect(pipeline.user).to eq bridge.user
      expect(pipeline.project).to eq downstream_project
      expect(bridge.reload.sourced_pipeline.pipeline).to eq pipeline
      expect(pipeline.triggered_by_pipeline).to eq upstream_pipeline
      expect(pipeline.source_bridge).to eq bridge
    end

    it 'updates bridge status when downstream pipeline gets processed' do
      expect(pipeline.reload).to be_created
      expect(bridge.reload).to be_success
    end

    context 'when bridge already has a downstream pipeline' do
      before do
        bridge.create_sourced_pipeline!(
          source_pipeline: bridge.pipeline,
          source_project: bridge.project,
          project: bridge.project,
          pipeline: create(:ci_pipeline, project: bridge.project)
        )
      end

      it 'does not create another pipeline' do
        expect { subject }.not_to change { Ci::Pipeline.count }
        expect(subject).to be_error
        expect(subject.message).to eq("Already has a downstream pipeline")
      end
    end
  end

  context 'when bridge cannot transition to running state' do
    let(:bridge) do
      create(
        :ci_bridge,
        status: :success,
        user: user,
        options: trigger,
        pipeline: upstream_pipeline
      )
    end

    before do
      downstream_project.add_developer(user)
      stub_ci_pipeline_yaml_file(YAML.dump(rspec: { script: 'rspec' }))
    end

    it 'returns an error without creating a pipeline' do
      expect { subject }.not_to change { Ci::Pipeline.count }
      expect(subject).to be_error
      expect(subject.message).to eq('Cannot run the bridge, status: success')
    end

    it 'does not change the bridge status' do
      expect { subject }.not_to change { bridge.reload.status }
    end
  end
end
