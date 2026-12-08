# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Boards::Lists::BaseUpdate, feature_category: :planning_views do
  include GraphqlHelpers

  let(:current_user) { nil }
  let(:mutation) { described_class.new(object: nil, context: query_context, field: nil) }

  describe '#resolve' do
    let(:list) { instance_double(List) }

    it 'raises Gitlab::AbstractMethodError when update_list is not implemented' do
      allow(mutation).to receive(:can_read_list?).with(list).and_return(true)

      expect { mutation.resolve(list: list) }.to raise_error(Gitlab::AbstractMethodError)
    end

    it 'raises Gitlab::AbstractMethodError when can_read_list? is not implemented' do
      allow(mutation).to receive(:update_list)

      expect { mutation.resolve(list: list) }.to raise_error(Gitlab::AbstractMethodError)
    end
  end
end
