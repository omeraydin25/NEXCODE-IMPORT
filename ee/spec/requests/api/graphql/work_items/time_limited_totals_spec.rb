# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'WorkItemConnection.timeLimitedTotals', feature_category: :team_planning do
  include GraphqlHelpers

  let_it_be(:group) { create(:group, :private) }
  let_it_be(:project) { create(:project, :private, group: group) }
  let_it_be(:user) { create(:user, developer_of: group) }
  let_it_be(:weighted_items) { [2, 3].map { |weight| create(:work_item, project: project, weight: weight) } }
  let_it_be(:unweighted_item) { create(:work_item, project: project) }

  let(:limit) { 3 }
  let(:filters) { '' }
  let(:query) do
    <<~GQL
    query($path: ID!) {
      namespace(fullPath: $path) {
        workItems(includeDescendants: true#{filters}) { timeLimitedTotals(limit: #{limit}) { count weight } }
      }
    }
    GQL
  end

  let(:totals) { graphql_data_at(:namespace, :work_items, :time_limited_totals) }

  def run_query
    post_graphql(query, current_user: user, variables: { path: group.full_path })
  end

  context 'when weights are licensed' do
    before do
      stub_licensed_features(issue_weights: true)
    end

    it 'returns the count and total weight within the fast read statement timeout' do
      expect(ApplicationRecord).to receive(:with_fast_read_statement_timeout).and_call_original

      run_query

      expect(totals).to eq('count' => 3, 'weight' => '5')
    end

    it 'computes both totals in one statement' do
      aggregates = ActiveRecord::QueryRecorder.new { run_query }.log.grep(/COUNT\(\*\)|SUM\(/)

      expect(aggregates).to contain_exactly(a_string_including('COUNT(*), COALESCE(SUM(weight), 0)'))
    end

    context 'when the collection has more items than the limit' do
      let(:limit) { 2 }

      it 'returns limit + 1 as the count and no weight' do
        run_query

        expect(totals).to eq('count' => 3, 'weight' => nil)
      end
    end

    context 'when the sort uses offset pagination' do
      let(:filters) { ', sort: LABEL_PRIORITY_ASC' }

      it 'returns the count and total weight' do
        run_query

        expect(totals).to eq('count' => 3, 'weight' => '5')
      end
    end

    context 'when no items match' do
      let(:filters) { ', state: closed' }

      it 'returns zero for both' do
        run_query

        expect(totals).to eq('count' => 0, 'weight' => '0')
      end
    end

    context 'when the limit is above the maximum' do
      let(:limit) { 1001 }

      it 'returns an error' do
        run_query

        expect(graphql_errors).to include(a_hash_including('message' => a_string_including('limit')))
      end
    end

    context 'when the totals exceed the time limit' do
      before do
        allow(ApplicationRecord).to receive(:with_fast_read_statement_timeout).and_raise(ActiveRecord::QueryCanceled)
      end

      it 'returns null and logs the timeout with the parent', :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:log_exception).with(
          an_instance_of(ActiveRecord::QueryCanceled),
          {
            Labkit::Fields::ADDITIONAL_DETAILS => 'work_item_connection_time_limited_totals',
            Labkit::Fields::GL_NAMESPACE_ID => group.id
          }
        )

        run_query

        expect(graphql_errors).to be_nil
        expect(totals).to be_nil
      end
    end
  end

  context 'with a granular token' do
    let(:pat) { create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary), permissions: permissions) }
    let(:boundary) { group }

    before do
      stub_licensed_features(issue_weights: true)
    end

    def run_query
      post_graphql(query, token: { personal_access_token: pat }, variables: { path: path })
    end

    shared_examples 'a granular token check on the totals' do |parent_permission|
      context 'when the token can read work items' do
        let(:permissions) { [parent_permission, 'read_work_item'] }

        it 'returns the totals' do
          run_query

          expect(totals).to eq('count' => 3, 'weight' => '5')
        end
      end

      context 'when the token cannot read work items' do
        let(:permissions) { [parent_permission] }

        it 'does not return the totals' do
          run_query

          expect(totals).to be_nil
        end
      end
    end

    context 'when the parent is a group' do
      let(:path) { group.full_path }

      it_behaves_like 'a granular token check on the totals', 'read_namespace'
    end

    context 'when the parent is a project' do
      let(:path) { project.full_path }
      let(:boundary) { project }
      let(:totals) { graphql_data_at(:project, :work_items, :time_limited_totals) }
      let(:query) do
        <<~GQL
        query($path: ID!) {
          project(fullPath: $path) {
            workItems { timeLimitedTotals(limit: #{limit}) { count weight } }
          }
        }
        GQL
      end

      it_behaves_like 'a granular token check on the totals', 'read_project'
    end
  end

  context 'when the parent is not a namespace or project' do
    let(:totals) { graphql_data_at(:current_user, :work_items, :time_limited_totals) }
    let(:query) do
      <<~GQL
      query {
        currentUser { workItems(state: opened) { timeLimitedTotals(limit: #{limit}) { count weight } } }
      }
      GQL
    end

    before do
      stub_licensed_features(issue_weights: true)
    end

    it 'returns the count without a weight' do
      post_graphql(query, current_user: user)

      expect(graphql_errors).to be_nil
      expect(totals).to eq('count' => 3, 'weight' => nil)
    end
  end

  context 'when weights are not licensed' do
    before do
      stub_licensed_features(issue_weights: false)
    end

    it 'returns the count without a weight' do
      run_query

      expect(graphql_errors).to be_nil
      expect(totals).to eq('count' => 3, 'weight' => nil)
    end
  end
end
