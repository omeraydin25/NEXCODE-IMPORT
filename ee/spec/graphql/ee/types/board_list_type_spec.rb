# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['BoardList'], feature_category: :planning_views do
  include GraphqlHelpers

  it 'has specific fields' do
    expected_fields = %w[milestone iteration max_issue_count max_issue_weight assignee total_issue_weight status]

    expect(described_class).to include_graphql_fields(*expected_fields)
  end

  describe 'total_issue_weight' do
    let_it_be(:user) { create(:user) }
    let_it_be(:project) { create(:project) }
    let_it_be(:label) { create(:label, project: project) }
    let_it_be(:list) { create(:list, board: create(:board, project: project), label: label) }

    subject(:total_issue_weight) { resolve_field(:total_issue_weight, list, current_user: user) }

    before_all do
      project.add_guest(user)
      create(:labeled_issue, project: project, labels: [label], weight: 3)
      create(:labeled_issue, project: project, labels: [label], weight: 4)
    end

    it { is_expected.to eq(7) }

    context 'when the query times out' do
      before do
        allow_next_instance_of(Boards::Issues::ListService) do |service|
          allow(service).to receive(:metadata).and_raise(ActiveRecord::QueryCanceled)
        end
      end

      it { is_expected.to be_nil }
    end

    context 'when the query times out with the issue count also requested' do
      let(:query) do
        <<~GQL
          { boardList(id: "#{list.to_global_id}") { issuesCount totalIssueWeight } }
        GQL
      end

      it 'tries the query once and returns nil for both fields' do
        expect(ApplicationRecord).to receive(:with_fast_read_statement_timeout).once
          .and_raise(ActiveRecord::QueryCanceled)

        result = run_with_clean_state(query, context: { current_user: user })

        expect(result.dig('data', 'boardList')).to eq('issuesCount' => nil, 'totalIssueWeight' => nil)
      end
    end
  end
end
