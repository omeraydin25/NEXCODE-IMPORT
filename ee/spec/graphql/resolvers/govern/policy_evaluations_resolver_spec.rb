# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::Govern::PolicyEvaluationsResolver, feature_category: :security_policy_management do
  include GraphqlHelpers
  include_context 'with policy store service authorization'
  include_context 'with policy store group containers'

  let(:args) { {} }

  subject(:result) do
    resolve(
      described_class, obj: container, args: args, ctx: { current_user: current_user },
      field_opts: { connection_extension: Gitlab::Graphql::Extensions::ForwardOnlyExternallyPaginatedArrayExtension }
    )
  end

  specify do
    expect(described_class).to have_nullable_graphql_type(::Types::Govern::PolicyEvaluationType.connection_type)
  end

  shared_examples 'no evaluations' do
    it 'returns nil, so clients show evaluations as unknown rather than as none' do
      expect(result).to be_nil
    end
  end

  context 'when the parent is an organization' do
    it_behaves_like 'no evaluations'

    context 'with filters and pagination arguments' do
      let(:args) do
        {
          policy_id: non_existing_record_id, verdict: 'allow', evaluated_before: 12.hours.ago,
          first: 10, after: 'token'
        }
      end

      it_behaves_like 'no evaluations'
    end
  end

  context 'when the parent is a group' do
    let(:container) { group }

    it_behaves_like 'no evaluations'
  end

  context 'when the parent is a project' do
    let(:container) { build_stubbed(:project, organization: organization) }

    it_behaves_like 'no evaluations'
  end
end
