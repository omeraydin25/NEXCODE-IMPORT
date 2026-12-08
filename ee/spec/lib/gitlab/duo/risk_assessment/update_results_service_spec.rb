# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Duo::RiskAssessment::UpdateResultsService, feature_category: :dap_code_review do
  let_it_be(:merge_request) { build_stubbed(:merge_request) }
  let_it_be(:workflow) { build_stubbed(:duo_workflows_workflow, merge_request: merge_request) }

  let(:areas) { [{ name: 'db', level: 'high', reason: 'db/migrate/x.rb drops a column.' }] }

  subject(:execute) do
    described_class.new(
      merge_request: merge_request,
      workflow: workflow,
      diff_sha: merge_request.diff_head_sha,
      areas: areas
    ).execute
  end

  it 'succeeds' do
    expect(execute).to be_success
  end
end
