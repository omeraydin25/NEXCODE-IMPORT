# frozen_string_literal: true

RSpec.shared_examples 'an aggregation engine authorizing granular tokens' do |engine_field, permission,
    parent_permission|
  let(:user) { current_user }
  let(:request) { post_graphql(engine_query, token: { personal_access_token: pat }) }

  it_behaves_like 'authorizing granular token permissions for GraphQL', [permission, parent_permission]

  it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
    [permission, parent_permission] do
    let(:skipped_data_path) { [query_type, :analytics, engine_field, :aggregated, :nodes, :total_count] }
  end

  it_behaves_like 'denying a granular token that only authorizes the parent of a field', parent_permission do
    let(:parent_data_path) { [query_type, :analytics] }
    let(:field_data_path) { [query_type, :analytics, engine_field] }
  end
end
