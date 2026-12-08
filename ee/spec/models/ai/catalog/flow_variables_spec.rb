# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::FlowVariables, feature_category: :runner_execution do
  let_it_be(:project) { create(:project, :in_group) }
  let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, :for_flow, project: project) }
  let_it_be(:other_consumer) { create(:ai_catalog_item_consumer, :for_flow, project: project) }
  let_it_be(:variable) { create(:ai_catalog_item_consumer_variable, item_consumer: item_consumer, key: 'TOKEN') }
  let_it_be(:other_variable) { create(:ai_catalog_item_consumer_variable, item_consumer: other_consumer) }
  let_it_be(:workflow) { create(:duo_workflows_workflow, project: project, ai_catalog_item: item_consumer.item) }

  subject(:flow_variables) { described_class.new(workflow) }

  describe '#to_runner_variables' do
    it 'returns the masked variables of the consumer of the workflow item only' do
      expect(flow_variables.to_runner_variables).to eq([
        { key: 'TOKEN', value: variable.value, public: false, masked: true, raw: true }
      ])
    end

    context 'when the workflow has only the catalog item version, as real runs do' do
      let(:workflow) do
        build(:duo_workflows_workflow, project: project, ai_catalog_item_version: item_consumer.item.latest_version)
      end

      it 'returns the variables of the consumer of the version item' do
        expect(flow_variables.to_runner_variables.pluck(:key)).to eq(['TOKEN'])
      end
    end

    context 'when the workflow has no catalog item' do
      let(:workflow) { build(:duo_workflows_workflow, project: project) }

      it { expect(flow_variables.to_runner_variables).to eq([]) }
    end

    context 'when there is no workflow' do
      let(:workflow) { nil }

      it { expect(flow_variables.to_runner_variables).to eq([]) }
    end

    context 'when the flow runs only GitLab-controlled code' do
      before do
        allow(workflow).to receive(:foundational_flow)
          .and_return(instance_double(::Ai::Catalog::FoundationalFlow, gitlab_hosted_runner_only: true))
      end

      it 'passes no variables, because they could run code a Maintainer cannot otherwise run' do
        expect(flow_variables.to_runner_variables).to eq([])
      end
    end

    context 'when the flow is enabled in another project' do
      let(:workflow) { build(:duo_workflows_workflow, project: create(:project), ai_catalog_item: item_consumer.item) }

      it { expect(flow_variables.to_runner_variables).to eq([]) }
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(ai_catalog_flow_variables: false)
      end

      it { expect(flow_variables.to_runner_variables).to eq([]) }

      it 'reads no project, item version or variable' do
        fresh = described_class.new(::Ai::DuoWorkflows::Workflow.find(workflow.id))
        recorder = ActiveRecord::QueryRecorder.new(skip_cached: false) { fresh.to_runner_variables }

        # Primary-key lookups go through SQL functions such as find_projects_by_id.
        tables = /projects|ai_catalog_item_versions|ai_catalog_item_consumer_variables/
        expect(recorder.log.grep(tables)).to be_empty
      end
    end
  end

  describe '#keys' do
    it 'returns the variable keys as symbols' do
      expect(flow_variables.keys).to eq([:TOKEN])
    end

    it 'reads only the key column, so no value is decrypted', :aggregate_failures do
      recorder = ActiveRecord::QueryRecorder.new(skip_cached: false) { flow_variables.keys }
      variable_queries = recorder.log.grep(/FROM "ai_catalog_item_consumer_variables"/)

      expect(variable_queries).to all(match(/SELECT "ai_catalog_item_consumer_variables"\."key" FROM/))
      expect(variable_queries).not_to be_empty
    end
  end

  describe '.for_build' do
    let_it_be(:pipeline) { create(:ci_pipeline, project: project, source: :duo_workflow) }
    let_it_be(:build) { create(:ci_build, pipeline: pipeline) }

    subject(:keys) { described_class.for_build(build).keys }

    it 'returns no variables when the workflow cannot be resolved' do
      expect(keys).to eq([])
    end

    context 'when the workload links the workflow' do
      before do
        create(:duo_workflows_workload, workflow: workflow, workload: create(:ci_workload, pipeline: pipeline))
      end

      it { is_expected.to eq([:TOKEN]) }
    end

    context 'when only the job definition names the workflow' do
      before do
        allow(build).to receive(:yaml_variables)
          .and_return([{ key: 'DUO_WORKFLOW_WORKFLOW_ID', value: workflow.id.to_s }])
      end

      it { is_expected.to eq([:TOKEN]) }

      context 'when the workflow belongs to another project' do
        let_it_be(:other_variable) { create(:ai_catalog_item_consumer_variable, key: 'OTHER_TOKEN') }
        let_it_be(:other_workflow) do
          create(:duo_workflows_workflow,
            project: other_variable.project, ai_catalog_item: other_variable.item_consumer.item)
        end

        before do
          allow(build).to receive(:yaml_variables)
            .and_return([{ key: 'DUO_WORKFLOW_WORKFLOW_ID', value: other_workflow.id.to_s }])
        end

        it { is_expected.to eq([]) }
      end
    end
  end
end
