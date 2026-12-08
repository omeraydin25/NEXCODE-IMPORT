# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['MergeRequestRiskCriteriaFile'], feature_category: :dap_code_review do
  subject { described_class }

  it { is_expected.to have_graphql_fields(:layer, :commit_sha, :web_path) }

  it 'accepts :ai_workflows in its own object-level authorization scopes' do
    expect(described_class.authorization_scopes).to include(:ai_workflows)
  end
end
