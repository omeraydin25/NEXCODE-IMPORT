# frozen_string_literal: true

RSpec.shared_examples 'a decision service requiring' do |keyword|
  it "requires #{keyword}" do
    expect { described_class.new(current_user: current_user) }
      .to raise_error(ArgumentError, /#{keyword}/)
  end
end
