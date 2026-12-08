# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::PipelineExecutionPolicies::PrefillVariablesService, '#execute',
  feature_category: :security_policy_management do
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
    create(:project, :custom_repo, files: {
      'policy-ci.yml' => YAML.dump(policy_ci_config),
      'other-policy-ci.yml' => YAML.dump(
        'variables' => { 'OTHER_KEY' => { 'value' => 'other val', 'description' => 'other description' } },
        'policy-job' => { 'stage' => '.pipeline-policy-pre', 'script' => 'echo' }
      ),
      'invalid-policy-ci.yml' => YAML.dump(
        'variables' => { 'INVALID_KEY' => { 'value' => 'val', 'description' => 'description' } },
        'policy-job' => { 'stage' => '.pipeline-policy-pre' }
      ),
      'conflicting-policy-ci.yml' => YAML.dump(
        'variables' => { 'PEP_KEY1' => { 'value' => 'higher val', 'description' => 'higher description' } },
        'policy-job' => { 'stage' => '.pipeline-policy-pre', 'script' => 'echo' }
      )
    })
  end

  let_it_be_with_reload(:policy_management_project) do
    create(:project, :custom_repo, files: {
      'policy-ci.yml' => YAML.dump(policy_ci_config),
      'nested-ci.yml' => YAML.dump(
        'include' => [{ 'project' => policy_ci_project.full_path, 'file' => 'policy-ci.yml', 'ref' => 'master' }]
      )
    })
  end

  let_it_be(:project) { create(:project, :custom_repo, files: { 'README.md' => '' }) }
  let_it_be(:user) { create(:user, maintainer_of: project) }

  let_it_be(:policy_configuration) do
    create(:security_orchestration_policy_configuration, project: project,
      security_policy_management_project: policy_management_project)
  end

  let(:sha) { project.repository.commit(ref).sha }
  let(:ref) { project.default_branch }
  let(:policies) { [policy_including(policy_ci_project, 'policy-ci.yml')] }
  let(:policy_variables) do
    { 'PEP_KEY1' => { value: 'pep val 1', description: 'pep description 1', options: ['pep val 1', 'x'] } }
  end

  let(:other_variables) { { 'OTHER_KEY' => { value: 'other val', description: 'other description' } } }

  subject(:result) { described_class.new(project: project, current_user: user, sha: sha, ref: ref).execute }

  before do
    allow_next_instance_of(Gitlab::Security::Orchestration::ProjectPipelineExecutionPolicies) do |instance|
      allow(instance).to receive(:configs).and_return(policies)
    end
  end

  def policy_including(included_project, file)
    build(:pipeline_execution_policy_config, policy_config: policy_configuration,
      policy: build(:pipeline_execution_policy,
        content: { include: [{ project: included_project.full_path, file: file, ref: 'master' }] }))
  end

  context 'when the user can read the included project' do
    before_all do
      policy_ci_project.add_developer(user)
    end

    it 'returns the policy variables with a description' do
      expect(result).to eq(policy_variables)
    end

    context 'when the policy include has rules on the pipeline source' do
      let(:policies) do
        [build(:pipeline_execution_policy_config, policy_config: policy_configuration,
          policy: build(:pipeline_execution_policy, content: {
            include: [{ project: policy_ci_project.full_path, file: 'policy-ci.yml', ref: 'master',
                        rules: [{ if: '$CI_PIPELINE_SOURCE == "web"' }] }]
          }))]
      end

      it 'resolves the rules as a web pipeline' do
        expect(result).to eq(policy_variables)
      end
    end

    context 'when compiling the policy config raises a config error' do
      before do
        allow(Gitlab::Ci::Config).to receive(:new)
          .with(anything, hash_including(pipeline_policy_context: anything))
          .and_raise(Gitlab::Ci::Config::ConfigError)
      end

      it 'returns no variables and logs it' do
        expect(Gitlab::AppJsonLogger).to receive(:warn)
          .with(hash_including('message' => /variables skipped/)).once

        expect(result).to eq({})
      end
    end

    context 'when the policy config is invalid' do
      let(:policies) { [policy_including(policy_ci_project, 'missing.yml')] }

      it 'returns no variables and logs the first error' do
        expect(Gitlab::AppJsonLogger).to receive(:warn)
          .with(hash_including('message' => /variables skipped: .*missing\.yml/, policy_name: policies.first.name))
          .once

        expect(result).to eq({})
      end
    end

    context 'when the policy config has an invalid job' do
      let(:policies) { [policy_including(policy_ci_project, 'invalid-policy-ci.yml')] }

      it 'returns no variables and logs the first error' do
        expect(Gitlab::AppJsonLogger).to receive(:warn)
          .with(hash_including('message' => /variables skipped: .*policy-job/, policy_name: policies.first.name))
          .once

        expect(result).to eq({})
      end
    end

    context 'with multiple policies' do
      let(:policies) do
        [
          policy_including(policy_ci_project, 'policy-ci.yml'),
          policy_including(policy_ci_project, 'other-policy-ci.yml')
        ]
      end

      it 'returns the variables of every policy' do
        expect(result).to eq(policy_variables.merge(other_variables))
      end

      context 'when policies define the same variable' do
        let(:policies) do
          [
            policy_including(policy_ci_project, 'policy-ci.yml'),
            policy_including(policy_ci_project, 'conflicting-policy-ci.yml')
          ]
        end

        it 'keeps the variable of the policy listed last, which has the highest precedence' do
          expect(result['PEP_KEY1']).to eq(value: 'higher val', description: 'higher description')
        end
      end

      context 'when the policies exceed the shared timeout' do
        before do
          allow(Gitlab::Ci::Config).to receive(:new).and_call_original
          allow(Gitlab::Ci::Config).to receive(:new)
            .with(anything, hash_including(pipeline_policy_context: anything))
            .and_wrap_original do |original, *args, **kwargs|
              past_deadline = Gitlab::Metrics::System.monotonic_time + described_class::TIMEOUT

              original.call(*args, **kwargs).tap do
                allow(Gitlab::Metrics::System).to receive(:monotonic_time).and_return(past_deadline)
              end
            end
        end

        it 'stops compiling the remaining policies and keeps the highest-precedence one' do
          expect(Gitlab::AppJsonLogger).to receive(:warn)
            .with(hash_including('message' => /budget exceeded/, ::Labkit::Fields::GL_PROJECT_ID => project.id))

          expect(result).to eq(other_variables)
          expect(Gitlab::Ci::Config).to have_received(:new)
            .with(anything, hash_including(pipeline_policy_context: anything)).once
        end
      end

      context 'when the user cannot read one of the policy includes' do
        let(:policies) do
          [
            policy_including(policy_ci_project, 'other-policy-ci.yml'),
            policy_including(policy_management_project, 'policy-ci.yml')
          ]
        end

        before do
          policy_management_project.project_setting.update!(spp_repository_pipeline_access: false)
        end

        it 'returns only the variables of the readable policies and logs the skipped one' do
          expect(Gitlab::AppJsonLogger).to receive(:warn)
            .with(hash_including('message' => /variables skipped/, policy_name: policies.last.name)).once

          expect(result).to eq(other_variables)
        end
      end
    end
  end

  # Security: policy variables must only reflect what the viewer's own policy pipeline can include
  context 'when the user cannot read the included project' do
    it 'does not return the policy variables' do
      expect(result).to eq({})
    end
  end

  context 'when the policy includes a security policy project file' do
    let(:policies) { [policy_including(policy_management_project, 'policy-ci.yml')] }

    context 'when the security policy project grants pipeline access' do
      before do
        policy_management_project.project_setting.update!(spp_repository_pipeline_access: true)
      end

      it 'returns the policy variables without the user having access' do
        expect(Ability.allowed?(user, :download_code, policy_management_project)).to be(false)
        expect(result).to eq(policy_variables)
      end

      context 'when that file includes a project the user cannot read' do
        let(:policies) { [policy_including(policy_management_project, 'nested-ci.yml')] }

        it 'does not return the policy variables' do
          expect(result).to eq({})
        end
      end
    end

    context 'when the security policy project does not grant pipeline access' do
      before do
        policy_management_project.project_setting.update!(spp_repository_pipeline_access: false)
      end

      it 'does not return the policy variables' do
        expect(result).to eq({})
      end
    end
  end
end
