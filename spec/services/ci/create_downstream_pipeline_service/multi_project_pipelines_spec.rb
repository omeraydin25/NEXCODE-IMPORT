# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::CreateDownstreamPipelineService, '#execute', feature_category: :continuous_integration do
  include Ci::PipelineMessageHelpers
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

  context 'when user can create pipeline in a downstream project' do
    let(:stub_ci_yaml) { true }

    before do
      downstream_project.add_developer(user)
      stub_ci_pipeline_yaml_file(YAML.dump(rspec: { script: 'rspec' })) if stub_ci_yaml
    end

    it 'creates only one new pipeline' do
      expect { subject }
        .to change { Ci::Pipeline.count }.by(1)
      expect(subject).to be_success
    end

    it 'creates a new pipeline in a downstream project' do
      expect(pipeline.user).to eq bridge.user
      expect(pipeline.project).to eq downstream_project
      expect(bridge.reload.sourced_pipeline.pipeline).to eq pipeline
      expect(pipeline.triggered_by_pipeline).to eq upstream_pipeline
      expect(pipeline.source_bridge).to eq bridge
      expect(pipeline.source_bridge).to be_a ::Ci::Bridge
    end

    it_behaves_like 'logs downstream pipeline creation' do
      let(:downstream_pipeline) { pipeline }
      let(:expected_root_pipeline) { upstream_pipeline }
      let(:expected_hierarchy_size) { 2 }
      let(:expected_downstream_relationship) { :multi_project }
    end

    it 'updates bridge status when downstream pipeline gets processed' do
      expect(pipeline.reload).to be_created
      expect(bridge.reload).to be_success
    end

    it 'returns and tracks an error for invalid status transitions' do
      allow(bridge).to receive(:success!).and_raise(
        StateMachines::InvalidTransition.new(
          bridge,
          Ci::Bridge.state_machines[:status],
          'success'
        )
      )

      expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
        instance_of(Ci::Bridge::InvalidTransitionError),
        { bridge_id: bridge.id, downstream_pipeline_id: anything }
      ) do |error|
        expect(error.backtrace).to be_present
      end

      expect(subject).to be_error
    end

    it 'triggers the upstream pipeline duration calculation', :sidekiq_inline do
      expect { subject }
        .to change { upstream_pipeline.reload.duration }.from(nil).to(an_instance_of(Integer))
    end

    context 'when the downstream project belongs to a different organization' do
      let(:other_organization) { create(:organization) }

      before do
        downstream_project.namespace.update!(organization: other_organization)
        downstream_project.project_namespace.update!(organization: other_organization)
        downstream_project.update!(organization: other_organization)
      end

      it 'drops the bridge' do
        expect(subject).to be_error
        expect(bridge.reload).to be_failed
        expect(bridge.failure_reason).to eq('downstream_bridge_project_not_found')
      end
    end

    context 'when the bridge contains `inputs` within its options' do
      let(:stub_ci_yaml) { false }

      let_it_be(:spec_inputs_config) do
        <<~YAML
          spec:
            inputs:
              stage:
                default: deploy
              suffix:
                default: job
          ---
          test-$[[ inputs.suffix ]]:
            stage: $[[ inputs.stage ]]
            script: run tests
        YAML
      end

      shared_examples 'creates a downstream pipeline with the inputs provided' do
        it 'creates the correct jobs as per input specification' do
          subject

          expect(pipeline.builds.first.name).to eq('test-build')
          expect(pipeline.builds.first.stage).to eq('deploy')
          expect(pipeline.source_bridge).to eq bridge
          expect(bridge.reload.sourced_pipeline.pipeline).to eq pipeline
          expect(pipeline.triggered_by_pipeline).to eq upstream_pipeline
        end
      end

      context 'when the downstream pipeline is for another project' do
        let(:trigger) do
          {
            trigger: {
              project: downstream_project.full_path,
              file: '.gitlab-ci.yml',
              inputs: {
                stage: 'deploy',
                suffix: 'build'
              }
            }
          }
        end

        before do
          downstream_project.repository.create_file(user, '.gitlab-ci.yml', spec_inputs_config, message: 'spec inputs',
            branch_name: downstream_project.default_branch)
        end

        it_behaves_like 'creates a downstream pipeline with the inputs provided'

        it 'enqueues PipelineCreationMetricsWorker with inputs count' do
          expect(Ci::PipelineCreationMetricsWorker)
            .to receive(:perform_async).with(kind_of(Integer), 2, [], kind_of(Hash))

          subject
        end
      end

      context 'when the downstream pipeline is for the same project' do
        let(:trigger) do
          {
            trigger: {
              include: {
                local: 'child-pipeline.yml',
                inputs: {
                  stage: 'deploy',
                  suffix: 'build'
                }
              }
            }
          }
        end

        before do
          upstream_project.repository.create_file(user, 'child-pipeline.yml', spec_inputs_config, message: 'inputs',
            branch_name: upstream_project.default_branch)
          upstream_pipeline.update!(sha: upstream_project.commit.id)
        end

        it_behaves_like 'creates a downstream pipeline with the inputs provided'

        it 'does not track the usage of inputs because the inputs are in the internal include' do
          expect { subject }.not_to trigger_internal_events('create_pipeline_with_inputs')

          subject
        end
      end
    end

    context 'when bridge job has already any downstream pipeline' do
      before do
        bridge.create_sourced_pipeline!(
          source_pipeline: bridge.pipeline,
          source_project: bridge.project,
          project: bridge.project,
          pipeline: create(:ci_pipeline, project: bridge.project)
        )
      end

      it 'exits without creating a pipeline' do
        expect(Ci::CreatePipelineService).not_to receive(:new)
        expect(subject).to be_error
        expect(subject.message).to eq("Already has a downstream pipeline")
      end
    end

    context 'when target ref is not specified' do
      let(:trigger) do
        { trigger: { project: downstream_project.full_path } }
      end

      it 'is using default branch name' do
        expect(pipeline.ref).to eq 'master'
      end
    end

    context 'when downstream pipeline has yaml configuration error' do
      before do
        stub_ci_pipeline_yaml_file(YAML.dump(job: { invalid: 'yaml' }))
      end

      it 'creates only one new pipeline' do
        expect { subject }
          .to change { Ci::Pipeline.count }.by(1)
        expect(subject).to be_error
        expect(subject.message)
          .to match_array(["jobs job config should implement the script:, run:, or trigger: keyword"])
      end

      it 'creates a new pipeline in a downstream project' do
        expect(pipeline.user).to eq bridge.user
        expect(pipeline.project).to eq downstream_project
        expect(bridge.reload.sourced_pipeline.pipeline).to eq pipeline
        expect(pipeline.triggered_by_pipeline).to eq upstream_pipeline
        expect(pipeline.source_bridge).to eq bridge
        expect(pipeline.source_bridge).to be_a ::Ci::Bridge
      end

      it 'updates the bridge status when downstream pipeline gets processed' do
        expect(pipeline.reload).to be_failed
        expect(bridge.reload).to be_failed
      end
    end

    context 'when downstream pipeline creation errors out' do
      let(:stub_ci_yaml) { false }

      before do
        stub_ci_pipeline_yaml_file(YAML.dump(invalid: { yaml: 'error' }))
      end

      shared_examples 'drops the bridge with error messages' do
        it 'creates only one new pipeline' do
          expect { subject }
            .to change { Ci::Pipeline.count }.by(1)
          expect(subject).to be_error
          expect(subject.message)
            .to match_array(["jobs invalid config should implement the script:, run:, or trigger: keyword"])
        end

        it 'creates a new pipeline in the downstream project' do
          expect(pipeline.user).to eq bridge.user
          expect(pipeline.project).to eq downstream_project
        end

        it 'drops the bridge and stores the error messages', :aggregate_failures do
          expect(pipeline.reload).to be_failed
          expect(bridge.reload).to be_failed
          expect(bridge.failure_reason).to eq('downstream_pipeline_creation_failed')
          expect(bridge.downstream_errors)
            .to match_array(["jobs invalid config should implement the script:, run:, or trigger: keyword"])
        end
      end

      it_behaves_like 'drops the bridge with error messages'
    end

    context 'when bridge job status update raises state machine errors' do
      let(:stub_ci_yaml) { false }

      before do
        stub_ci_pipeline_yaml_file(YAML.dump(invalid: { yaml: 'error' }))
        bridge.drop!
      end

      it 'returns the error' do
        expect { subject }.not_to change { downstream_project.ci_pipelines.count }
        expect(subject).to be_error
        expect(subject.message).to eq('Can not run a failed bridge')
      end
    end

    context 'when bridge job has YAML variables defined' do
      let(:yaml_variables) { [{ key: 'BRIDGE', value: 'var', public: true }] }

      before do
        downstream_project.update!(ci_pipeline_variables_minimum_override_role: :developer)
      end

      it 'passes bridge variables to downstream pipeline' do
        expect(pipeline.variables.first)
          .to have_attributes(key: 'BRIDGE', value: 'var')
      end
    end

    context 'when pipeline variables are defined' do
      before do
        create_or_replace_pipeline_variables(upstream_pipeline, key: 'PIPELINE_VARIABLE', value: 'my-value')
      end

      it 'does not pass pipeline variables directly downstream' do
        pipeline.variables.map(&:key).tap do |variables|
          expect(variables).not_to include 'PIPELINE_VARIABLE'
        end
      end

      context 'when using YAML variables interpolation' do
        let(:yaml_variables) { [{ key: 'BRIDGE', value: '$PIPELINE_VARIABLE-var', public: true }] }

        before do
          downstream_project.update!(ci_pipeline_variables_minimum_override_role: :developer)
        end

        it 'makes it possible to pass pipeline variable downstream' do
          pipeline.variables.find { |var| var.key == 'BRIDGE' }.tap do |variable|
            expect(variable.value).to eq 'my-value-var'
          end
        end

        context 'when downstream project does not allow user-defined variables for multi-project pipelines' do
          before do
            downstream_project.update!(ci_pipeline_variables_minimum_override_role: :maintainer)
          end

          it 'does not create a new pipeline' do
            expect { subject }
              .not_to change { Ci::Pipeline.count }
            expect(subject).to be_error
            expect(subject.message).to match_array(["Insufficient permissions to set pipeline variables"])
          end

          it 'ignores variables passed downstream from the bridge' do
            pipeline.variables.map(&:key).tap do |variables|
              expect(variables).not_to include 'BRIDGE'
            end
          end

          it 'sets errors', :aggregate_failures do
            subject

            expect(bridge.reload).to be_failed
            expect(bridge.failure_reason).to eq('downstream_pipeline_creation_failed')
            expect(bridge.downstream_errors).to eq(['Insufficient permissions to set pipeline variables'])
          end
        end
      end

      context 'when a pipeline variable has a nil value and pipeline variables are forwarded' do
        let(:trigger) do
          {
            trigger: {
              project: downstream_project.full_path,
              branch: 'feature',
              forward: { pipeline_variables: true }
            }
          }
        end

        before do
          create_or_replace_pipeline_variables(upstream_pipeline, key: 'NIL_VARIABLE', value: nil)
          downstream_project.update!(ci_pipeline_variables_minimum_override_role: :developer)
        end

        it 'creates the downstream pipeline and forwards the variable' do
          expect { subject }.to change { Ci::Pipeline.count }.by(1)

          expect(pipeline.variables.find { |var| var.key == 'NIL_VARIABLE' }.value).to be_nil
        end
      end
    end

    # TODO: Move this context into a feature spec that uses
    # multiple pipeline processing services. Location TBD in:
    # https://gitlab.com/gitlab-org/gitlab/issues/36216
    context 'when configured with bridge job rules', :sidekiq_inline do
      before do
        stub_ci_pipeline_yaml_file(config)
        downstream_project.add_maintainer(upstream_project.first_owner)
      end

      let(:config) do
        <<-YAML
          hello:
            script: echo world

          bridge-job:
            rules:
              - if: $CI_COMMIT_REF_NAME == "master"
            trigger:
              project: #{downstream_project.full_path}
              branch: master
        YAML
      end

      let(:primary_pipeline) do
        Ci::CreatePipelineService.new(upstream_project, upstream_project.first_owner, { ref: 'master' })
          .execute(:push, save_on_errors: false)
          .payload
      end

      let(:bridge)  { primary_pipeline.processables.find_by(name: 'bridge-job') }
      let(:service) { described_class.new(upstream_project, upstream_project.first_owner) }

      context 'that include the bridge job' do
        it 'creates the downstream pipeline' do
          expect { subject }
            .to change { downstream_project.ci_pipelines.count }.by(1)
          expect(subject).to be_error
          expect(subject.message).to eq("Already has a downstream pipeline")
        end
      end
    end

    context 'when user does not have access to push protected branch of downstream project' do
      before do
        create(:protected_branch, :maintainers_can_push, project: downstream_project, name: 'feature')
      end

      it 'changes status of the bridge build' do
        subject

        expect(bridge.reload).to be_failed
        expect(bridge.failure_reason).to eq 'insufficient_bridge_permissions'
      end
    end

    context 'when downstream pipeline is for a tag' do
      let(:trigger) do
        {
          trigger: {
            project: downstream_project.full_path,
            branch: "#{Gitlab::Git::TAG_REF_PREFIX}v1.0.0"
          }
        }
      end

      context 'when user has access to create tags' do
        it 'creates the downstream pipeline' do
          expect { subject }.to change { downstream_project.ci_pipelines.count }.by(1)
          expect(subject).to be_success
        end
      end

      context 'when user does not have access to create protected tags' do
        before do
          create(:protected_tag, :maintainers_can_create, project: downstream_project, name: 'v*')
        end

        it 'changes status of the bridge build' do
          subject

          expect(bridge.reload).to be_failed
          expect(bridge.failure_reason).to eq 'insufficient_bridge_permissions'
        end
      end
    end

    context 'when the target ref is a workload ref' do
      let(:workload_ref) { "refs/workloads/abc123/head" }

      let(:trigger) do
        {
          trigger: {
            project: downstream_project.full_path,
            branch: workload_ref
          }
        }
      end

      it 'does not create a downstream pipeline' do
        expect { subject }.not_to change { Ci::Pipeline.count }
        expect(subject).to be_error
        expect(subject.message).to eq("Pre-conditions not met")
      end

      it 'drops the bridge with insufficient_bridge_permissions' do
        subject

        expect(bridge.reload).to be_failed
        expect(bridge.failure_reason).to eq 'insufficient_bridge_permissions'
      end
    end

    context 'when there is no such branch in downstream project' do
      let(:trigger) do
        {
          trigger: {
            project: downstream_project.full_path,
            branch: 'invalid_branch'
          }
        }
      end

      it 'does not create a pipeline and drops the bridge' do
        expect { subject }.not_to change { downstream_project.ci_pipelines.count }
        expect(subject).to be_error
        expect(subject.message).to match_array(['Reference not found'])

        expect(bridge.reload).to be_failed
        expect(bridge.failure_reason).to eq('downstream_pipeline_creation_failed')
        expect(bridge.downstream_errors).to eq(['Reference not found'])
      end
    end

    context 'when downstream pipeline has a branch rule and does not satisfy' do
      before do
        stub_ci_pipeline_yaml_file(config)
      end

      let(:config) do
        <<-YAML
          hello:
            script: echo world
            only:
              - invalid_branch
        YAML
      end

      it 'does not create a pipeline and drops the bridge' do
        expect { subject }.not_to change { downstream_project.ci_pipelines.count }
        expect(subject).to be_error
        expect(subject.message).to match_array([sanitize_message(Ci::Pipeline.rules_failure_message)])

        expect(bridge.reload).to be_failed
        expect(bridge.failure_reason).to eq('downstream_pipeline_creation_failed')
        expect(bridge.downstream_errors).to match_array(
          [sanitize_message(Ci::Pipeline.rules_failure_message)])
      end
    end

    context 'when downstream pipeline has invalid YAML' do
      before do
        stub_ci_pipeline_yaml_file(config)
      end

      let(:config) do
        <<-YAML
          test:
            stage: testx
            script: echo 1
        YAML
      end

      it 'creates the pipeline but drops the bridge' do
        expect { subject }.to change { downstream_project.ci_pipelines.count }.by(1)
        expect(subject).to be_error
        expect(subject.message).to eq(
          ["test job: chosen stage testx does not exist; available stages are .pre, build, test, deploy, .post"]
        )

        expect(bridge.reload).to be_failed
        expect(bridge.failure_reason).to eq('downstream_pipeline_creation_failed')
        expect(bridge.downstream_errors).to eq(
          ['test job: chosen stage testx does not exist; available stages are .pre, build, test, deploy, .post']
        )
      end
    end

    context 'when downstream pipeline has workflow rule' do
      before do
        stub_ci_pipeline_yaml_file(config)
        downstream_project.update!(ci_pipeline_variables_minimum_override_role: :developer)
      end

      let(:config) do
        <<-YAML
          workflow:
            rules:
              - if: $my_var

          regular-job:
            script: 'echo Hello, World!'
        YAML
      end

      context 'when passing the required variable' do
        let(:yaml_variables) { [{ key: 'my_var', value: 'var', public: true }] }

        it 'creates the pipeline' do
          expect { subject }.to change { downstream_project.ci_pipelines.count }.by(1)
          expect(subject).to be_success

          expect(bridge.reload).to be_success
        end
      end

      context 'when not passing the required variable' do
        it 'does not create the pipeline' do
          expect { subject }.not_to change { downstream_project.ci_pipelines.count }
        end
      end
    end

    context 'when a downstream pipeline has sibling pipelines' do
      it_behaves_like 'logs downstream pipeline creation' do
        let(:downstream_pipeline) { pipeline }
        let(:expected_root_pipeline) { upstream_pipeline }
        let(:expected_downstream_relationship) { :multi_project }

        # New downstream, plus upstream, plus two children of upstream created below
        let(:expected_hierarchy_size) { 4 }

        before do
          create_list(:ci_pipeline, 2, child_of: upstream_pipeline)
        end
      end
    end
  end
end
