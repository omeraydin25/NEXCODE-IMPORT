# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Mcp::StoredZipEntry, feature_category: :mcp_server do
  let(:zip_bytes) do
    Zip::OutputStream.write_buffer do |zos|
      zos.put_next_entry('a.txt', nil, nil, Zip::Entry::STORED)
      zos.write('abcdefghij')
      zos.put_next_entry('b.txt', nil, nil, Zip::Entry::STORED)
      zos.write('NEXT')
    end.string
  end

  let(:io) { StringIO.new(zip_bytes) }
  let(:entry) { Zip::File.open_buffer(StringIO.new(zip_bytes)).find_entry('a.txt') }

  subject(:stored_entry) { described_class.open(io, entry) }

  it 'reads from the first byte of the entry' do
    expect(stored_entry.read(3)).to eq('abc')
  end

  it 'skips forward', :aggregate_failures do
    stored_entry.skip(5)

    expect(stored_entry.pos).to eq(5)
    expect(stored_entry.read(3)).to eq('fgh')
  end

  it 'stops reading at the end of the entry', :aggregate_failures do
    stored_entry.skip(8)

    expect(stored_entry.read(10)).to eq('ij')
    expect(stored_entry.read(1)).to be_nil
  end

  it 'stops skipping at the end of the entry', :aggregate_failures do
    stored_entry.skip(100)

    expect(stored_entry.pos).to eq(10)
    expect(stored_entry.read(1)).to be_nil
  end

  context 'when the entry is not the first in the archive' do
    let(:entry) { Zip::File.open_buffer(StringIO.new(zip_bytes)).find_entry('b.txt') }

    it 'reads from the first byte of that entry' do
      expect(stored_entry.read(10)).to eq('NEXT')
    end
  end

  context 'when the local header is missing' do
    let(:io) { StringIO.new(zip_bytes.dup.tap { |bytes| bytes[0, 4] = 'XXXX' }) }

    it 'raises a zip error' do
      expect { stored_entry }.to raise_error(Zip::Error, 'No local header for a.txt')
    end
  end
end
