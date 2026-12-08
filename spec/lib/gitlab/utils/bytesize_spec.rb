# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Utils::Bytesize, feature_category: :source_code_management do
  describe '.too_long_message' do
    using RSpec::Parameterized::TableSyntax

    where(:size, :max_size, :message) do
      6 | 7 | nil
      7 | 7 | nil
      8 | 7 | 'is too long (8 B). The maximum size is 7 B.'
    end

    with_them do
      it { expect(described_class.too_long_message(size, max_size)).to eq(message) }
    end
  end
end
