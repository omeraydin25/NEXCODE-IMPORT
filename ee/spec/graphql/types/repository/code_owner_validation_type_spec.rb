# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['RepositoryCodeownerValidation'], feature_category: :source_code_management do
  include GraphqlHelpers

  specify { expect(described_class.graphql_name).to eq('RepositoryCodeownerValidation') }

  specify do
    expect(::EE::Types::Repository::CodeOwnerValidationType).to have_graphql_fields(
      :total,
      :validation_errors
    ).at_least
  end

  it 'skips granular token authorization because the parent authorizes' do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:skip_reason]).to eq('parent_authorizes')
    expect(directive.arguments[:parent_authorizes]).to eq(%w[read_code])
  end
end
