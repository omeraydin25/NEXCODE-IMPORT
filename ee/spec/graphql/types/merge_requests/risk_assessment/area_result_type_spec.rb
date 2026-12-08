# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['MergeRequestRiskAreaResult'], feature_category: :dap_code_review do
  subject { described_class }

  it 'exposes the area fields' do
    is_expected.to have_graphql_fields(
      :name, :layer, :status, :risk_level, :assessed_risk_level, :minimum_level, :files_count, :reason
    )
  end

  it 'accepts :ai_workflows in its own object-level authorization scopes' do
    expect(described_class.authorization_scopes).to include(:ai_workflows)
  end
end
