# frozen_string_literal: true

# Requires `call_reader`, which runs the reader's ClickHouse path.
RSpec.shared_examples 'a reader that surfaces a failed Siphon probe' do
  it 'raises like a failed main ClickHouse query instead of reading the legacy table' do
    allow(::Gitlab::ClickHouse).to receive(:siphon_enabled?).with('events')
      .and_raise(::ClickHouse::Client::Error, 'boom')
    expect(::ClickHouse::Client).not_to receive(:select)

    expect { call_reader }.to raise_error(::ClickHouse::Client::Error, 'boom')
  end
end
