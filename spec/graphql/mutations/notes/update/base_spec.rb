# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Notes::Update::Base, feature_category: :team_planning do
  include GraphqlHelpers

  let(:current_user) { nil }
  let(:mutation) { described_class.new(object: nil, context: query_context, field: nil) }

  describe '#resolve' do
    it 'raises Gitlab::AbstractMethodError when pre_update_checks! is not implemented' do
      allow(mutation).to receive(:verify_notes_update_rate_limit!)
      allow(mutation).to receive(:authorized_find!).and_return(instance_double(Note))

      expect { mutation.resolve({}) }.to raise_error(Gitlab::AbstractMethodError)
    end
  end
end
