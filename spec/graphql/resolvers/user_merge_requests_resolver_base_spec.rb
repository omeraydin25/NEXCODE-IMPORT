# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::UserMergeRequestsResolverBase, feature_category: :code_review_workflow do
  include GraphqlHelpers

  let(:current_user) { nil }
  let(:resolver) { described_class.new(object: nil, context: query_context, field: nil) }

  describe '#user_role' do
    it 'raises Gitlab::AbstractMethodError' do
      expect { resolver.user_role }.to raise_error(Gitlab::AbstractMethodError)
    end
  end
end
