# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['MergeRequestRiskAssessment'], feature_category: :dap_code_review do
  expected_fields = %i[
    id status risk_level area_results criteria_files changed_files_count assessed_files_count head_sha stale created_at
    completed_at duo_workflow_id
  ]

  subject { described_class }

  it { is_expected.to have_graphql_fields(expected_fields) }

  it 'accepts :ai_workflows in its own object-level authorization scopes' do
    expect(described_class.authorization_scopes).to include(:ai_workflows)
  end
end
