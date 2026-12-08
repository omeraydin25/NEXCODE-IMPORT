# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['MLCandidateLinks'], feature_category: :mlops do
  it 'has the expected fields' do
    expected_fields = %w[showPath artifact_path]

    expect(described_class).to include_graphql_fields(*expected_fields)
  end

  it 'skips granular token authorization because the parent authorizes', :aggregate_failures do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:skip_reason]).to eq('parent_authorizes')
    expect(directive.arguments[:parent_authorizes]).to eq(%w[read_ml_flow_run])
  end
end
