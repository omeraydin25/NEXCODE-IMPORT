# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::FoundationalFlow::RiskAssessment::Context, feature_category: :dap_code_review do
  let(:project) { build_stubbed(:project) }
  let(:resource) { build_stubbed(:merge_request, target_project: project) }
  let(:areas_resolver) { instance_double(Gitlab::Duo::RiskAssessment::AreasResolver) }
  let(:areas) { [db, docs, invalid] }

  let(:db) { area('db', ['db/**/*', '!db/docs/**'], minimum_level: 'high') }
  let(:docs) { area('docs', ['doc/**/*']) }
  let(:invalid) { area('scratch', ['tmp/**/*'], criteria: nil) }

  let(:schema) do
    JSONSchemer.schema(
      Rails.root.join('app/validators/json_schemas/agent_platform/agent_platform_risk_assessment_context/1.0.0.json')
    )
  end

  let(:runtime_context) do
    Ai::DuoWorkflows::AdditionalContext::RuntimeContext.new(
      project: project,
      resource: resource,
      goal: nil,
      primary_branch: nil
    )
  end

  subject(:context) { described_class.call(runtime_context: runtime_context) }

  def area(name, file_filters, minimum_level: nil, criteria: 'low: anything.')
    Gitlab::Duo::RiskAssessment::Area.new(
      name: name,
      file_filters: file_filters,
      minimum_level: minimum_level,
      criteria: criteria,
      layer: :project,
      project_id: project.id,
      commit_sha: 'a' * 40
    )
  end

  before do
    allow(Gitlab::Duo::RiskAssessment::AreasResolver)
      .to receive(:new).with(project)
      .and_return(areas_resolver)

    allow(areas_resolver)
      .to receive(:execute).with(resource)
      .and_return(Gitlab::Duo::RiskAssessment::AreasResolver::Result.new(areas: areas, files: []))
  end

  describe '.call' do
    it 'sends the valid areas the merge request changes, in the format of the criteria file' do
      expect(context).to eq('areas' => [db.to_criteria_h, docs.to_criteria_h])
    end

    it 'is valid against the agent_platform_risk_assessment_context schema' do
      expect(schema.valid?(context)).to be(true), schema.validate(context).to_a.inspect
    end

    context 'when the merge request changes no area' do
      let(:areas) { [] }

      it 'sends no areas' do
        expect(context).to eq('areas' => [])
      end
    end
  end

  describe '.areas_for', :use_clean_rails_memory_store_caching do
    it 'resolves the areas once for the same merge request head', :aggregate_failures do
      2.times { expect(described_class.areas_for(resource)).to eq([db.to_criteria_h, docs.to_criteria_h]) }

      expect(areas_resolver).to have_received(:execute).once
    end

    it 'resolves the areas again for a new merge request head' do
      allow(resource).to receive(:diff_head_sha).and_return('a' * 40, 'b' * 40)

      2.times { described_class.areas_for(resource) }

      expect(areas_resolver).to have_received(:execute).twice
    end
  end
end
