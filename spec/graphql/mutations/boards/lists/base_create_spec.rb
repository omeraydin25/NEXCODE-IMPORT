# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Boards::Lists::BaseCreate, feature_category: :planning_views do
  include GraphqlHelpers

  let(:current_user) { nil }
  let(:mutation) { described_class.new(object: nil, context: query_context, field: nil) }

  describe '#resolve' do
    it 'raises Gitlab::AbstractMethodError when create_list is not implemented' do
      allow(mutation).to receive(:authorized_find!).and_return(instance_double(Board))

      expect { mutation.resolve(backlog: true) }.to raise_error(Gitlab::AbstractMethodError)
    end
  end
end
