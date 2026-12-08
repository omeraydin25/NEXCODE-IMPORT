# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::WorkloadAgents, feature_category: :duo_agent_platform do
  let(:workflow) { create(:duo_workflows_workflow) }

  describe '#list' do
    let(:agents) { [{ 'name' => 'reviewer', 'description' => 'Reviews diffs.', 'toolset' => %w[read_file] }] }

    subject(:list) { described_class.new(workflow).list }

    def attach_run(yaml_variables, created_at: Time.current)
      workload = create(:ci_workload, project: workflow.project, created_at: created_at)
      create(:ci_build, pipeline: workload.pipeline, project: workflow.project, yaml_variables: yaml_variables)
      workflow.workflows_workloads.create!(workload: workload, project: workflow.project)
    end

    def agents_variable(value)
      [{ key: 'DUO_WORKFLOW_AGENTS', value: value }]
    end

    it 'returns nil when the session has no CI run' do
      expect(list).to be_nil
    end

    it 'returns the agents the latest run received' do
      attach_run(agents_variable('[]'), created_at: 1.day.ago)
      attach_run(agents_variable(::Gitlab::Json.dump(agents)))

      expect(list).to eq(agents)
    end

    it 'returns an empty list when the run received no agents' do
      attach_run(agents_variable('[]'))

      expect(list).to eq([])
    end

    it 'returns nil when GitLab sent the run no DUO_WORKFLOW_AGENTS' do
      attach_run([{ key: 'DUO_WORKFLOW_GOAL', value: 'goal' }])

      expect(list).to be_nil
    end

    it 'returns nil when the variable cannot be parsed' do
      attach_run(agents_variable('not json'))

      expect(list).to be_nil
    end

    it 'returns nil when the variable is valid JSON but not an array' do
      attach_run(agents_variable('{}'))

      expect(list).to be_nil
    end
  end
end
