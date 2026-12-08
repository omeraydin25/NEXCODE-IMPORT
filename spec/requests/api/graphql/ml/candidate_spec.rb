# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.mlCandidate', feature_category: :mlops do
  include GraphqlHelpers

  let_it_be(:project) { create(:project, :private) }
  let_it_be(:current_user) { project.owner }
  let_it_be(:candidate) { create(:ml_candidates, project: project) }
  let_it_be(:a) { Array.new(3) { |step| create(:ml_candidate_metrics, candidate: candidate, name: 'a', step: step) } }
  let_it_be(:b) { create(:ml_candidate_metrics, candidate: candidate, name: 'b') }
  let_it_be(:c) { create(:ml_candidate_metrics, candidate: candidate, name: 'c') }

  let(:user) { current_user }
  let(:boundary_object) { project }
  let(:candidate_selection) { 'id' }
  let(:query) { graphql_query_for(:ml_candidate, { id: global_id_of(candidate) }, candidate_selection) }
  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

  def post_query
    post_graphql(query, current_user: current_user)
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_ml_flow_run]

  it 'returns the candidate' do
    post_query

    expect(graphql_data_at(:ml_candidate, :id)).to eq(global_id_of(candidate).to_s)
  end

  context 'when the ml_candidate_metrics_pagination feature flag is disabled' do
    before do
      stub_feature_flags(ml_candidate_metrics_pagination: false)
    end

    it 'returns nothing' do
      post_query

      expect(graphql_data_at(:ml_candidate)).to be_nil
    end
  end

  context 'when the ml_candidate_metrics_pagination feature flag is enabled for another project' do
    before do
      stub_feature_flags(ml_candidate_metrics_pagination: create(:project))
    end

    it 'returns nothing' do
      post_query

      expect(graphql_data_at(:ml_candidate)).to be_nil
    end
  end

  context 'when the user cannot read the project experiments' do
    let(:current_user) { create(:user) }

    it 'returns nothing' do
      post_query

      expect(graphql_data_at(:ml_candidate)).to be_nil
    end
  end

  context 'when the experiment is marked for deletion' do
    let(:query) do
      deleted_candidate = create(:ml_candidates, project: project,
        experiment: create(:ml_experiments, project: project, deleted_on: Time.current))

      graphql_query_for(:ml_candidate, { id: global_id_of(deleted_candidate) }, candidate_selection)
    end

    it 'returns nothing' do
      post_query

      expect(graphql_data_at(:ml_candidate)).to be_nil
    end
  end

  describe 'latestMetrics' do
    let(:latest_metrics_args) { { first: 2 } }
    let(:candidate_selection) do
      query_graphql_field(:latest_metrics, latest_metrics_args, <<~FIELDS)
        nodes { name step history(first: 2) { id } }
        pageInfo { hasNextPage endCursor }
      FIELDS
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_ml_flow_run]

    it 'returns the first page of metric names with their recent values, newest first' do
      post_query

      expect(graphql_data_at(:ml_candidate, :latest_metrics, :nodes)).to eq([
        { 'name' => 'a', 'step' => 2, 'history' => [a[2], a[1]].map { |m| { 'id' => global_id_of(m).to_s } } },
        { 'name' => 'b', 'step' => 0, 'history' => [{ 'id' => global_id_of(b).to_s }] }
      ])
      expect(graphql_data_at(:ml_candidate, :latest_metrics, :page_info, :has_next_page)).to be(true)
    end

    it 'returns the next page for the end cursor of the first page', :aggregate_failures do
      post_query
      end_cursor = graphql_data_at(:ml_candidate, :latest_metrics, :page_info, :end_cursor)
      next_page = query_graphql_field(:latest_metrics, { after: end_cursor }, 'nodes { name } pageInfo { hasNextPage }')

      expect(end_cursor).to be_present

      post_graphql(graphql_query_for(:ml_candidate, { id: global_id_of(candidate) }, next_page),
        current_user: current_user)

      expect(graphql_data_at(:ml_candidate, :latest_metrics, :nodes, :name)).to eq(['c'])
      expect(graphql_data_at(:ml_candidate, :latest_metrics, :page_info, :has_next_page)).to be(false)
    end

    context 'with a cursor that is not Base64' do
      let(:latest_metrics_args) { { after: '!' } }

      it 'returns an error' do
        post_query

        expect(graphql_errors).to include(a_hash_including('message' => 'Please provide a valid cursor'))
      end
    end

    context 'with a cursor that is not UTF-8' do
      let(:latest_metrics_args) { { after: Base64.strict_encode64("\xFF") } }

      it 'returns an error' do
        post_query

        expect(graphql_errors).to include(a_hash_including('message' => 'Please provide a valid cursor'))
      end
    end

    context 'with a cursor that contains a NUL byte' do
      let(:latest_metrics_args) { { after: Base64.strict_encode64("\0") } }

      it 'returns an error' do
        post_query

        expect(graphql_errors).to include(a_hash_including('message' => 'Please provide a valid cursor'))
      end
    end

    context 'when the ml_candidate_metrics_pagination feature flag is disabled' do
      let(:query) do
        graphql_query_for(:ml_experiment, { id: global_id_of(candidate.experiment) },
          "candidates { nodes { #{candidate_selection} } }")
      end

      before do
        stub_feature_flags(ml_candidate_metrics_pagination: false)
      end

      it 'returns no metrics through other paths to the candidate' do
        post_query

        expect(graphql_data_at(:ml_experiment, :candidates, :nodes, 0, :latest_metrics, :nodes)).to eq([])
      end
    end

    context 'when every metric has several values' do
      let_it_be(:other_candidate) { create(:ml_candidates, project: project) }

      let(:latest_metrics_args) { {} }
      let(:query) { graphql_query_for(:ml_candidate, { id: global_id_of(other_candidate) }, candidate_selection) }

      def create_metrics(names)
        names.each do |name|
          Array.new(3) { |step| create(:ml_candidate_metrics, candidate: other_candidate, name: name, step: step) }
        end
      end

      it 'does not run queries per metric name', :aggregate_failures do
        create_metrics(%w[a b])
        post_query
        control = ActiveRecord::QueryRecorder.new(skip_cached: false) { post_query }

        create_metrics(%w[c d e])

        expect { post_query }.not_to exceed_all_query_limit(control)
        expect(graphql_data_at(:ml_candidate, :latest_metrics, :nodes, :history).flatten.size).to eq(10)
      end

      it 'runs one history query for aliases with different first values', :aggregate_failures do
        create_metrics(%w[a b])
        post_query
        control = ActiveRecord::QueryRecorder.new(skip_cached: false) { post_query }

        aliases = 'nodes { name one: history(first: 1) { step } two: history(first: 2) { step } }'
        query = graphql_query_for(:ml_candidate, { id: global_id_of(other_candidate) },
          query_graphql_field(:latest_metrics, {}, aliases))

        expect { post_graphql(query, current_user: current_user) }.not_to exceed_all_query_limit(control)
        expect(graphql_data_at(:ml_candidate, :latest_metrics, :nodes)).to eq(%w[a b].map do |name|
          { 'name' => name, 'one' => [{ 'step' => 2 }], 'two' => [{ 'step' => 2 }, { 'step' => 1 }] }
        end)
      end
    end
  end

  describe 'metrics' do
    let(:candidate_selection) { 'metrics(name: "a", first: 2) { nodes { id } pageInfo { hasNextPage } }' }

    it 'returns the newest values of the metric with the name' do
      post_query

      expect(graphql_data_at(:ml_candidate, :metrics, :nodes, :id)).to eq([a[2], a[1]].map { |m| global_id_of(m).to_s })
      expect(graphql_data_at(:ml_candidate, :metrics, :page_info, :has_next_page)).to be(true)
    end

    context 'when the ml_candidate_metrics_pagination feature flag is disabled' do
      let(:query) do
        graphql_query_for(:ml_experiment, { id: global_id_of(candidate.experiment) },
          "candidates { nodes { #{candidate_selection} } }")
      end

      before do
        stub_feature_flags(ml_candidate_metrics_pagination: false)
      end

      it 'returns no values for a name through other paths to the candidate' do
        post_query

        expect(graphql_data_at(:ml_experiment, :candidates, :nodes, 0, :metrics, :nodes)).to eq([])
      end
    end
  end

  describe 'types that their parent authorizes' do
    context 'with MlCandidateLatestMetric.history' do
      let(:candidate_selection) { 'latestMetrics { nodes { history { name } } }' }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_ml_flow_run] do
        let(:skipped_data_path) { [:ml_candidate, :latest_metrics, :nodes, 0, :history, 0, :name] }
      end
    end
  end
end
