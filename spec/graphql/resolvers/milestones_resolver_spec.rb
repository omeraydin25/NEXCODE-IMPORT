# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::MilestonesResolver, feature_category: :team_planning do
  include GraphqlHelpers

  let(:current_user) { nil }
  let(:resolver) { described_class.new(object: nil, context: query_context, field: nil) }

  describe '#resolve' do
    it 'raises Gitlab::AbstractMethodError when parent_id_parameters is not implemented' do
      expect { resolver.resolve }.to raise_error(Gitlab::AbstractMethodError)
    end
  end
end
