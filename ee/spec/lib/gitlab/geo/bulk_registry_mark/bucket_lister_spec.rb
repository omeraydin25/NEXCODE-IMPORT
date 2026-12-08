# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Geo::BulkRegistryMark::BucketLister, feature_category: :geo_replication do
  # Answers get_bucket like S3 ListObjects V1: sorted keys, prefix, marker and max-keys.
  let(:fake_storage_class) do
    Struct.new(:objects) do
      def get_bucket(_bucket, params)
        keys = objects.keys.sort.select { |key| key.start_with?(params['prefix']) }
        keys = keys.select { |key| key > params['marker'] } if params['marker']
        page = keys.first(params['max-keys'])
        contents = page.map { |key| { 'Key' => key, 'Size' => objects[key].to_s } }

        Struct.new(:body).new({ 'Contents' => contents, 'IsTruncated' => keys.size > page.size })
      end
    end
  end

  let(:objects) do
    {
      'artifacts/ab/cd/abcd1/2026_01_01/1/1/a.zip' => 10,
      'artifacts/ab/cd/abcd1/2026_01_02/2/2/b.zip' => 20,
      'artifacts/ab/cd/abcd2/2026_01_01/3/3/c.zip' => 30,
      'artifacts/ab/cd/abcd2/2026_01_01/4/4/d.zip' => 40,
      'artifacts/ab/cd/abcd3/2026_01_01/5/5/e.zip' => 50,
      'artifacts/ef/00/ef001/2026_01_01/6/6/f.zip' => 60
    }
  end

  let(:storage) { fake_storage_class.new(objects) }

  subject(:lister) { described_class.new(storage: storage, bucket: 'artifacts-bucket') }

  before do
    stub_const("#{described_class}::PAGE_SIZE", 2)
  end

  it 'lists every key under the prefix across pages, with sizes' do
    expect(lister.list('artifacts/ab/')).to eq(objects.except('artifacts/ef/00/ef001/2026_01_01/6/6/f.zip'))
    expect(lister.request_count).to eq(3)
  end

  it 'jumps past skipped prefixes' do
    listed = lister.list('artifacts/ab/', skip_prefixes: ['artifacts/ab/cd/abcd2/'])

    expect(listed.keys).to eq(%w[
      artifacts/ab/cd/abcd1/2026_01_01/1/1/a.zip
      artifacts/ab/cd/abcd1/2026_01_02/2/2/b.zip
      artifacts/ab/cd/abcd3/2026_01_01/5/5/e.zip
    ])
  end

  it 'lists a range between start_after and stop_before' do
    listed = lister.list('artifacts/ab/cd/abcd2/',
      start_after: 'artifacts/ab/cd/abcd2/2026_01_01/3/', stop_before: 'artifacts/ab/cd/abcd2/2026_01_01/4/')

    expect(listed).to eq('artifacts/ab/cd/abcd2/2026_01_01/3/3/c.zip' => 30)
  end

  it 'returns an empty hash when nothing matches' do
    expect(lister.list('artifacts/zz/')).to eq({})
  end

  it 'refuses a skip prefix without a trailing slash, which could list the same page forever' do
    expect { lister.list('a/', skip_prefixes: ['a/b']) }.to raise_error(ArgumentError, /end with/)
  end
end
