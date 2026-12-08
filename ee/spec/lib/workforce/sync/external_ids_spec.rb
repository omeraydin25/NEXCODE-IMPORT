# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Workforce::Sync::ExternalIds, feature_category: :value_stream_management do
  using RSpec::Parameterized::TableSyntax

  describe '.lowest and .highest' do
    where(:ids, :lowest, :highest) do
      %w[100016 100015]      | '100015' | '100016'
      %w[9 10]               | '9'      | '10'
      %w[7 007]              | '007'    | '7'
      %w[C-2 C-10 1]         | '1'      | 'C-2'
      %w[100001 100001]      | '100001' | '100001'
      []                     | nil      | nil
    end

    with_them do
      it 'does not depend on the order the source returns', :aggregate_failures do
        expect(described_class.lowest(ids)).to eq(lowest)
        expect(described_class.highest(ids)).to eq(highest)
        expect(described_class.lowest(ids.reverse)).to eq(lowest)
        expect(described_class.highest(ids.reverse)).to eq(highest)
      end
    end
  end
end
