# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'querying duoCodeReviewDefaultLevel', feature_category: :code_review_workflow do
  include GraphqlHelpers

  let_it_be(:project) { create(:project, :public) }

  let(:query) { graphql_query_for(:project, { full_path: project.full_path }, 'duoCodeReviewDefaultLevel') }

  it 'returns the default level of the project' do
    allow(::Gitlab::Duo::CodeReview).to receive(:default_level).with(project).and_return('standard')

    post_graphql(query, current_user: create(:user))

    expect(graphql_data_at(:project, :duo_code_review_default_level)).to eq('STANDARD')
  end

  it 'returns null for anonymous users' do
    post_graphql(query)

    expect(graphql_data_at(:project, :duo_code_review_default_level)).to be_nil
  end

  it 'resolves for only one project in a request' do
    other_project = create(:project, :public)
    query = graphql_query_for(:projects, { full_paths: [project.full_path, other_project.full_path] },
      'nodes { duoCodeReviewDefaultLevel }')

    post_graphql(query, current_user: create(:user))

    expect_graphql_errors_to_include(/field can be requested only for 1 Project\(s\) at a time/)
  end
end
