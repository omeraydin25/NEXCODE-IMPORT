# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['MlCandidateLatestMetric'], feature_category: :mlops do
  it 'has the expected fields' do
    expect(described_class).to include_graphql_fields(*%w[id name value step history])
  end

  it 'checks its own granular token permission instead of the skip of its parent class' do
    directives = described_class.directives.select { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directives.map { |d| d.arguments.to_h }).to contain_exactly(
      { permissions: %w[read_ml_flow_run], boundary_type: 'project', boundary: 'project' }
    )
  end

  it 'checks read_ml_flow_run on the project on the field that returns a type it authorizes', :aggregate_failures do
    directive = described_class.fields['history'].directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }
    args = directive.arguments.keyword_arguments

    expect(args[:permissions]).to eq(%w[read_ml_flow_run])
    expect(args[:boundary_type]).to eq('project')
    expect(args[:boundary]).to eq('project')
  end
end
