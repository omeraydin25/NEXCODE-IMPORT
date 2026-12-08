# frozen_string_literal: true

RSpec.shared_examples 'an MCP GraphQL tool that infers its root field' do |root_field|
  it 'does not configure an explicit operation name' do
    expect(tool.operation_name).to be_nil
  end

  it "has exactly one unconditional root field, #{root_field}", :aggregate_failures do
    root_fields = GraphQL.parse(tool.graphql_operation).definitions.first.selections

    expect(root_fields.map(&:name)).to eq([root_field])
    expect(root_fields.first.directives).to be_empty
  end
end
