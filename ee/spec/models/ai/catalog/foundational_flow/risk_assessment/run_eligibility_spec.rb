# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::FoundationalFlow::RiskAssessment::RunEligibility, feature_category: :dap_code_review do
  let(:project) { build_stubbed(:project) }
  let(:resource) { build_stubbed(:merge_request, target_project: project) }
  let(:areas) { [] }

  subject(:eligible) { described_class.call(project: project, resource: resource) }

  before do
    allow(Ai::Catalog::FoundationalFlow::RiskAssessment::Context).to receive(:areas_for).with(resource)
      .and_return(areas)
    allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
  end

  context 'when an area applies to the merge request' do
    let(:areas) { [{ 'name' => 'db', 'fileFilters' => ['db/**/*'], 'criteria' => 'low: anything.' }] }

    it { is_expected.to be(true) }
  end

  context 'when no area applies to the merge request' do
    it 'returns false and logs why', :aggregate_failures do
      expect(eligible).to be(false)
      expect(Gitlab::AppJsonLogger).to have_received(:info).with(
        message: 'Skipping risk assessment flow: no area applies to the merge request',
        Labkit::Fields::GL_PROJECT_ID => project.id,
        merge_request_id: resource.id
      )
    end
  end
end
