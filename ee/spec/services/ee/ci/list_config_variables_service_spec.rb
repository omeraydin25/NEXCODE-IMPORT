# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::ListConfigVariablesService,
  :use_clean_rails_memory_store_caching, feature_category: :pipeline_composition do
  include ReactiveCachingHelpers

  let_it_be(:ci_config) do
    {
      variables: {
        KEY1: { value: 'val 1', description: 'description 1' },
        KEY2: { value: 'val 2', description: '' },
        KEY3: { value: 'val 3' },
        KEY4: 'val 4'
      },
      test: {
        stage: 'test',
        script: 'echo'
      }
    }
  end

  let_it_be(:files) { { '.gitlab-ci.yml' => YAML.dump(ci_config) } }
  let_it_be(:project) { create(:project, :custom_repo, :auto_devops_disabled, files: files) }
  let_it_be(:user) { create(:user, maintainer_of: project) }

  let_it_be(:policy_ci_config) do
    {
      'variables' => {
        'PEP_KEY1' => { 'value' => 'pep val 1', 'description' => 'pep description 1', 'options' => ['pep val 1', 'x'] },
        'PEP_KEY2' => { 'value' => 'pep val 2' }
      },
      'policy-job' => { 'stage' => '.pipeline-policy-pre', 'script' => 'echo' }
    }
  end

  let_it_be(:policy_ci_project) do
    create(:project, :custom_repo, files: { 'policy-ci.yml' => YAML.dump(policy_ci_config) })
  end

  let_it_be(:policy_configuration) do
    create(:security_orchestration_policy_configuration, project: project,
      security_policy_management_project: create(:project, :custom_repo, files: { 'README.md' => '' }))
  end

  let(:ref) { project.default_branch }
  let(:service) { described_class.new(project, user) }
  let(:policies) do
    [build(:pipeline_execution_policy_config, policy_config: policy_configuration,
      policy: build(:pipeline_execution_policy,
        content: { include: [{ project: policy_ci_project.full_path, file: 'policy-ci.yml', ref: 'master' }] }))]
  end

  subject(:result) { service.execute(ref) }

  before do
    synchronous_reactive_cache(service)

    allow_next_instance_of(Gitlab::Security::Orchestration::ProjectPipelineExecutionPolicies) do |instance|
      allow(instance).to receive(:configs).and_return(policies)
    end
  end

  describe 'variables from pipeline execution policies' do
    let(:project_variables) do
      {
        'KEY1' => { value: 'val 1', description: 'description 1' },
        'KEY2' => { value: 'val 2', description: '' },
        'KEY3' => { value: 'val 3' },
        'KEY4' => { value: 'val 4' }
      }
    end

    let(:policy_variables) do
      { 'PEP_KEY1' => { value: 'pep val 1', description: 'pep description 1', options: ['pep val 1', 'x'] } }
    end

    context 'when the user can read the included project' do
      before_all do
        policy_ci_project.add_developer(user)
      end

      it 'returns the project variables and the policy variables with a description' do
        expect(result).to eq(project_variables.merge(policy_variables))
      end

      context 'when the project has no .gitlab-ci.yml' do
        let_it_be(:project) { create(:project, :custom_repo, :auto_devops_disabled, files: { 'README.md' => '' }) }

        before_all do
          project.add_maintainer(user)
        end

        it 'returns the policy variables' do
          expect(result).to eq(policy_variables)
        end
      end

      context 'when the ref does not exist' do
        let(:ref) { 'non-existent' }

        it 'returns no policy variables' do
          expect(result).to eq({})
        end
      end

      context 'when no project ref contains the sha' do
        before do
          allow(project.repository).to receive_messages(branch_names_contains: [], tag_names_contains: [])
        end

        it 'does not evaluate the policies' do
          expect(Gitlab::Security::Orchestration::ProjectPipelineExecutionPolicies).not_to receive(:new)

          expect(result).to eq({})
        end
      end
    end

    # Security: policy variables must only reflect what the viewer's own policy pipeline can include
    context 'when the user cannot read the included project' do
      it 'does not return the policy variables' do
        expect(result).to eq(project_variables)
      end

      it 'ignores prefill variables stored on the policy' do
        create(:security_policy, :pipeline_execution_policy, linked_projects: [project],
          security_orchestration_policy_configuration: policy_configuration,
          metadata: { prefill_variables: { 'STORED' => { value: 'v', description: 'd' } } })

        expect(result).to eq(project_variables)
      end
    end
  end
end
