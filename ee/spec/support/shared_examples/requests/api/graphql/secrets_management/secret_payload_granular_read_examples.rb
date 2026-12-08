# frozen_string_literal: true

RSpec.shared_examples 'a secret mutation payload read with read_secret' do |write_permission, payload_key|
  let(:payload_mutation) do
    graphql_mutation(mutation_name, params, "#{GraphqlHelpers.fieldnamerize(payload_key)} { name } errors")
  end

  def payload_pat(permissions)
    create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object), permissions: permissions)
  end

  def post_payload_mutation_with(permissions)
    post_graphql_mutation(payload_mutation, token: { personal_access_token: payload_pat(permissions) })
  end

  it 'returns the secret to a token that also holds read_secret', :aggregate_failures do
    post_payload_mutation_with([write_permission, :read_secret])

    expect_graphql_errors_to_be_empty
    expect(graphql_data_at(mutation_name, payload_key, :name)).to eq(secret_name)
  end

  it 'returns no secret to a token that only holds the write permission', :aggregate_failures do
    post_payload_mutation_with([write_permission])

    expect_graphql_errors_to_be_empty
    expect(graphql_data_at(mutation_name, :errors)).to be_empty
    expect(graphql_data_at(mutation_name, payload_key)).to be_nil
  end
end
