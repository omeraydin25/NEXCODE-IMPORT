# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::PackageMetadata::Connector::PackageVersionsPds, feature_category: :software_composition_analysis do
  let(:base_uri) { 'https://pmdb-dist-svc.staging.runway.gitlab.net/v1/package_versions' }
  let(:purl_type) { 'npm' }
  let(:sync_config) do
    instance_double(::PackageMetadata::SyncConfiguration, base_uri: base_uri, purl_type: purl_type)
  end

  let(:connector) { described_class.new(sync_config) }
  let(:ijwt) { 'package-versions-ijwt' }
  let(:cc_headers) { { 'x-gitlab-realm' => 'saas', 'x-gitlab-instance-id' => 'instance-uuid' } }
  let(:auth_headers) { cc_headers.merge('Authorization' => "Bearer #{ijwt}") }

  let(:reader) do
    instance_double(Gitlab::PackageMetadata::Connector::Archive::TarZstReader, each_entry: [entry])
  end

  let(:entry) do
    instance_double(Gitlab::PackageMetadata::Connector::Archive::TarZstReader::Entry,
      io: StringIO.new(%({"name":"a","version":"1.0.0","release_date":"1700000000"}\n)), chunk: 0)
  end

  before do
    allow(CloudConnector::Tokens).to receive(:get)
      .with(unit_primitive: :package_versions, resource: :instance).and_return(ijwt)
    allow(CloudConnector).to receive(:headers).with(nil).and_return(cc_headers)
    allow(Gitlab::PackageMetadata::Connector::Archive::TarZstReader).to receive(:new).and_return(reader)
  end

  def http_response(code:, body: nil, headers: {})
    instance_double(HTTParty::Response, code: code, success?: code.between?(200, 299), body: body, headers: headers)
  end

  def stub_all(query, response)
    allow(Gitlab::HTTP).to receive(:get)
      .with("#{base_uri}/all", query: query, headers: auth_headers).and_return(response)
  end

  def stub_download(url, response)
    allow(Gitlab::HTTP).to receive(:get).with(url, timeout: described_class::DOWNLOAD_TIMEOUT).and_return(response)
  end

  describe '.unit_primitive' do
    it { expect(described_class.unit_primitive).to eq(:package_versions) }
  end

  describe '#snapshot_years' do
    subject(:years_response) { connector.snapshot_years(start_year: 2016, end_year: 2017) }

    let(:query) { { purl_type: 'npm', start_year: 2016, end_year: 2017 } }

    context 'when PDS lists the years' do
      let(:body) do
        {
          years: [
            { year: 2016, until: 1_795_044_065,
              shards: [
                { shard: '0a', signed_url: 'https://r2/2016/0a' },
                { shard: '00', signed_url: 'https://r2/2016/00' }
              ] },
            { year: 2017, until: 1_795_044_065, shards: [{ shard: '00', signed_url: 'https://r2/2017/00' }] }
          ],
          not_published: [2015]
        }
      end

      before do
        stub_all(query, http_response(code: 200, body: body.to_json))
      end

      it 'returns each year with its cutoff and its shards in base-16 order', :aggregate_failures do
        expect(years_response).to be_ok
        expect(years_response.not_published).to eq([2015])
        expect(years_response.years.map(&:year)).to eq([2016, 2017])

        year = years_response.years.first
        expect(year).to be_complete
        expect(year.snapshot_until).to eq(1_795_044_065)
        expect(year.listed_shard_count).to eq(2)
        expect(year.shards).to eq([
          described_class::Shard.new(index: 0, url: 'https://r2/2016/00'),
          described_class::Shard.new(index: 10, url: 'https://r2/2016/0a')
        ])
      end
    end

    context 'when the purl type has a different registry id' do
      let(:purl_type) { 'gem' }

      it 'asks PDS by registry id' do
        stub_all(query.merge(purl_type: 'rubygem'), http_response(code: 200, body: { years: [] }.to_json))

        expect(years_response).to be_ok
      end
    end

    context 'without an end year' do
      subject(:years_response) { connector.snapshot_years(start_year: 2016) }

      it 'leaves end_year for PDS to default' do
        stub_all({ purl_type: 'npm', start_year: 2016 }, http_response(code: 200, body: { years: [] }.to_json))

        expect(years_response).to be_ok
      end
    end

    context 'when a listed shard has no URL' do
      before do
        body = { years: [{ year: 2016, until: 1, shards: [{ shard: '00', signed_url: 'u' }, { shard: '01' }] }] }
        stub_all(query, http_response(code: 200, body: body.to_json))
      end

      it 'keeps the shard and marks the year incomplete', :aggregate_failures do
        year = years_response.years.first

        expect(year).not_to be_complete
        expect(year.shards.map(&:url)).to eq(['u', nil])
      end
    end

    context 'when a listed shard has no id' do
      before do
        body = { years: [{ year: 2016, until: 1, shards: [{ shard: '00', signed_url: 'u' }, { signed_url: 'v' }] }] }
        stub_all(query, http_response(code: 200, body: body.to_json))
      end

      it 'logs it, drops it and marks the year incomplete', :aggregate_failures do
        expect(Gitlab::AppJsonLogger).to receive(:error)
          .with(hash_including(message: 'Skipping malformed PDS shard entry'))

        year = years_response.years.first

        expect(year).not_to be_complete
        expect(year.shards.map(&:index)).to eq([0])
        expect(year.listed_shard_count).to eq(2)
      end

      it 'logs through the real logger without a reserved log key' do
        expect { years_response }.not_to raise_error
      end
    end

    context 'when a listed shard id is not a string' do
      before do
        shards = [{ shard: '00', signed_url: 'u' }, { shard: 5, signed_url: 'v' }]
        body = { years: [{ year: 2016, until: 1, shards: shards }] }
        stub_all(query, http_response(code: 200, body: body.to_json))
      end

      it 'logs it, drops it and marks the year incomplete', :aggregate_failures do
        expect(Gitlab::AppJsonLogger).to receive(:error)
          .with(hash_including(message: 'Skipping malformed PDS shard entry', pds_shard: '5'))

        year = years_response.years.first

        expect(year).not_to be_complete
        expect(year.shards.map(&:index)).to eq([0])
      end
    end

    context 'when a listed shard id is not hexadecimal' do
      where(:shard_id) { %w[zz 0x 1g] }

      with_them do
        before do
          shards = [{ shard: '00', signed_url: 'u' }, { shard: shard_id, signed_url: 'v' }]
          body = { years: [{ year: 2016, until: 1, shards: shards }] }
          stub_all(query, http_response(code: 200, body: body.to_json))
        end

        it 'logs it, drops it and marks the year incomplete', :aggregate_failures do
          expect(Gitlab::AppJsonLogger).to receive(:error)
            .with(hash_including(message: 'Skipping malformed PDS shard entry', pds_shard: shard_id))

          year = years_response.years.first

          expect(year).not_to be_complete
          expect(year.shards.map(&:index)).to eq([0])
        end
      end
    end

    context 'when a listed shard id is long and malformed' do
      before do
        shards = [{ shard: '00', signed_url: 'u' }, { shard: 'z' * 30, signed_url: 'v' }]
        stub_all(query, http_response(code: 200, body: { years: [{ year: 2016, until: 1, shards: shards }] }.to_json))
      end

      it 'logs the id truncated to 20 characters' do
        expect(Gitlab::AppJsonLogger).to receive(:error)
          .with(hash_including(message: 'Skipping malformed PDS shard entry', pds_shard: "#{'z' * 17}..."))

        years_response
      end
    end

    context 'when a listed shard id is uppercase hexadecimal' do
      before do
        shards = [{ shard: '00', signed_url: 'u' }, { shard: '0A', signed_url: 'v' }]
        stub_all(query, http_response(code: 200, body: { years: [{ year: 2016, until: 1, shards: shards }] }.to_json))
      end

      it 'accepts it and keeps the year complete', :aggregate_failures do
        year = years_response.years.first

        expect(year).to be_complete
        expect(year.shards.map(&:index)).to eq([0, 10])
      end
    end

    context 'when a listed shard is not an object' do
      before do
        body = { years: [{ year: 2016, until: 1, shards: [{ shard: '00', signed_url: 'u' }, '01'] }] }
        stub_all(query, http_response(code: 200, body: body.to_json))
      end

      it 'logs it, drops it and marks the year incomplete', :aggregate_failures do
        expect(Gitlab::AppJsonLogger).to receive(:error)
          .with(hash_including(message: 'Skipping malformed PDS shard entry', pds_shard: ''))

        year = years_response.years.first

        expect(year).not_to be_complete
        expect(year.shards.map(&:index)).to eq([0])
      end
    end

    context 'when a year lists no shards' do
      before do
        stub_all(query, http_response(code: 200, body: { years: [{ year: 2016, until: 1, shards: [] }] }.to_json))
      end

      it 'marks the year incomplete, so it is never finished with nothing loaded', :aggregate_failures do
        expect(years_response.years.first).not_to be_complete
        expect(years_response.years.first.listed_shard_count).to eq(0)
      end
    end

    context 'when not_published is left out' do
      before do
        stub_all(query, http_response(code: 200, body: { years: [] }.to_json))
      end

      it 'reports no unpublished years' do
        expect(years_response.not_published).to eq([])
      end
    end

    context 'when a year entry is malformed' do
      before do
        body = { years: [{ year: '2016', until: 1, shards: [] }, 'x', { year: 2017, until: 1, shards: [] }] }
        stub_all(query, http_response(code: 200, body: body.to_json))
      end

      it 'logs each one with its year and skips only those', :aggregate_failures do
        expect(Gitlab::AppJsonLogger).to receive(:error)
          .with(hash_including(message: 'Skipping malformed PDS year entry', pds_year: '2016'))
        expect(Gitlab::AppJsonLogger).to receive(:error)
          .with(hash_including(message: 'Skipping malformed PDS year entry', pds_year: nil))

        expect(years_response.years.map(&:year)).to eq([2017])
      end

      it 'logs through the real logger without a reserved log key' do
        expect { years_response }.not_to raise_error
      end
    end

    context 'when the response has no years list' do
      before do
        stub_all(query, http_response(code: 200, body: { until: 1, shards: [] }.to_json))
      end

      it 'logs the keys it got and returns rejected', :aggregate_failures do
        expect(Gitlab::AppJsonLogger).to receive(:error)
          .with(hash_including(message: 'PDS returned an unexpected package versions response shape'))

        expect(years_response.status).to eq(:rejected)
      end
    end

    context 'when no year in the range is published (404 year_not_published)' do
      before do
        body = { error: 'no published snapshot for npm in 2016 to 2017', reason: 'year_not_published' }
        stub_all(query, http_response(code: 404, body: body.to_json))
      end

      it 'returns year_not_published without raising' do
        expect(years_response.status).to eq(:year_not_published)
      end
    end

    context 'when PDS answers 404 for another reason' do
      before do
        stub_all(query, http_response(code: 404, body: { error: 'not found' }.to_json))
      end

      it 'raises' do
        expect { years_response }.to raise_error(described_class::ResponseError, /404/)
      end
    end

    context 'when PDS asks to retry later (503)' do
      let(:body) { { error: 'snapshot not yet available for npm', reason: 'snapshot_not_yet_published' }.to_json }

      it 'returns retry_later with the Retry-After seconds', :aggregate_failures do
        stub_all(query, http_response(code: 503, body: body, headers: { 'retry-after' => '120' }))

        expect(years_response.status).to eq(:retry_later)
        expect(years_response.retry_after).to eq(120)
      end

      where(:header, :retry_after) do
        [
          ['010', 10],
          ['999999', 3600],
          ['soon', described_class::DEFAULT_RETRY_AFTER],
          ['0x10', described_class::DEFAULT_RETRY_AFTER],
          ['0', described_class::DEFAULT_RETRY_AFTER],
          ['-5', described_class::DEFAULT_RETRY_AFTER],
          ['Wed, 21 Oct 2015 07:28:00 GMT', described_class::DEFAULT_RETRY_AFTER]
        ]
      end

      with_them do
        it 'reads Retry-After as base-10 seconds, capped at an hour, or falls back to the default' do
          stub_all(query, http_response(code: 503, body: body, headers: { 'retry-after' => header }))

          expect(years_response.retry_after).to eq(retry_after)
        end
      end

      it 'falls back to the default wait when Retry-After is missing' do
        stub_all(query, http_response(code: 503, body: body, headers: {}))

        expect(years_response.retry_after).to eq(described_class::DEFAULT_RETRY_AFTER)
      end

      it 'logs the PDS reason cut to 100 characters' do
        long_reason = { error: 'busy', reason: 'r' * 150 }.to_json
        stub_all(query, http_response(code: 503, body: long_reason, headers: { 'retry-after' => '30' }))

        expect(Gitlab::AppJsonLogger).to receive(:info).with(hash_including(pds_reason: "#{'r' * 97}..."))

        years_response
      end

      it 'still retries later when the body is not a JSON error', :aggregate_failures do
        stub_all(query, http_response(code: 503, body: '<html>busy</html>', headers: { 'retry-after' => '30' }))

        expect(years_response.status).to eq(:retry_later)
        expect(years_response.retry_after).to eq(30)
      end
    end

    context 'when PDS answers 404 with an empty body' do
      before do
        stub_all(query, http_response(code: 404, body: nil))
      end

      it 'raises' do
        expect { years_response }.to raise_error(described_class::ResponseError, /404/)
      end
    end

    context 'when a 2xx answer has no JSON body' do
      where(:body) { [nil, '', '<html>maintenance</html>'] }

      with_them do
        before do
          stub_all(query, http_response(code: 200, body: body))
        end

        it 'logs the unexpected shape and returns rejected instead of raising', :aggregate_failures do
          expect(Gitlab::AppJsonLogger).to receive(:error)
            .with(hash_including(message: 'PDS returned an unexpected package versions response shape'))

          expect(years_response.status).to eq(:rejected)
        end
      end
    end

    context 'when PDS rejects the request (400)' do
      before do
        stub_all(query, http_response(code: 400, body: { error: 'bad start_year' }.to_json))
      end

      it 'logs and returns rejected', :aggregate_failures do
        expect(Gitlab::AppJsonLogger).to receive(:warn)
          .with(hash_including(message: 'Skipping purl_type: PDS rejected the request'))

        expect(years_response.status).to eq(:rejected)
      end

      it 'logs through the real logger without a deprecated log key' do
        expect(years_response.status).to eq(:rejected)
      end
    end

    context 'when PDS fails (500)' do
      before do
        stub_all(query, http_response(code: 500, body: ''))
      end

      it 'raises' do
        expect { years_response }.to raise_error(described_class::ResponseError, /500/)
      end
    end
  end

  describe '#shard_files' do
    subject(:shard_files) do
      connector.shard_files(described_class::Shard.new(index: 10, url: 'https://r2/0a'), snapshot_until: 1_795_044_065)
    end

    it 'returns snapshot files tagged with the year cutoff and the shard index' do
      stub_download('https://r2/0a', http_response(code: 200, body: 'archive'))

      expect(shard_files).to contain_exactly(
        an_object_having_attributes(sequence: 1_795_044_065, chunk: 10, snapshot?: true)
      )
    end

    context 'when a signed URL has expired (403)' do
      before do
        stub_download('https://r2/0a', http_response(code: 403))
      end

      it 'logs at info, since expiry is routine, and raises ExpiredUrlError', :aggregate_failures do
        expect(Gitlab::AppJsonLogger).to receive(:info)
          .with(hash_including(message: 'Package versions signed URL expired'))
        expect(Gitlab::AppJsonLogger).not_to receive(:error)

        expect { shard_files }.to raise_error(described_class::ExpiredUrlError)
      end
    end

    context 'when a download fails for another reason' do
      before do
        stub_download('https://r2/0a', http_response(code: 500))
      end

      it 'raises ResponseError, not ExpiredUrlError', :aggregate_failures do
        expect { shard_files }.to raise_error(described_class::ResponseError) do |error|
          expect(error).not_to be_a(described_class::ExpiredUrlError)
        end
      end
    end
  end

  context 'with real PDS archives' do
    let(:snapshot_until) { 1_795_044_065 }
    let(:year) { connector.snapshot_years(start_year: 2026, end_year: 2026).years.sole }

    def version_line(name)
      { name: name, version: '1.0.0', release_date: '1767304525' }.to_json
    end

    def tar_zst(entries)
      tar = StringIO.new
      Gem::Package::TarWriter.new(tar) do |writer|
        entries.each { |name, line| writer.add_file(name, 0o644) { |io| io.write("#{line}\n") } }
      end
      Zstd.compress(tar.string)
    end

    def file_tags(files)
      files.map { |file| [file.sequence, file.chunk, file.snapshot?] }
    end

    before do
      allow(Gitlab::PackageMetadata::Connector::Archive::TarZstReader).to receive(:new).and_call_original

      shards = [
        { shard: '01', signed_url: 'https://r2/2026/01' },
        { shard: '00', signed_url: 'https://r2/2026/00' },
        { shard: '02' }
      ]
      stub_all({ purl_type: 'npm', start_year: 2026, end_year: 2026 },
        http_response(code: 200, body: { years: [{ year: 2026, until: snapshot_until, shards: shards }] }.to_json))
      stub_download('https://r2/2026/00', http_response(code: 200,
        body: tar_zst('000000000.ndjson' => version_line('a'), '000000001.ndjson' => version_line('b'))))
      stub_download('https://r2/2026/01', http_response(code: 200,
        body: tar_zst('000000000.ndjson' => version_line('c'))))
    end

    it 'reads every NDJSON file of a shard, each tagged with the shard index and year cutoff', :aggregate_failures do
      files = connector.shard_files(year.shards[0], snapshot_until: year.snapshot_until)

      expect(file_tags(files)).to eq([[snapshot_until, 0, true], [snapshot_until, 0, true]])
      expect(files.flat_map(&:to_a)).to eq([
        { 'name' => 'a', 'version' => '1.0.0', 'release_date' => '1767304525' },
        { 'name' => 'b', 'version' => '1.0.0', 'release_date' => '1767304525' }
      ])
    end

    it 'tags a second shard with its own index', :aggregate_failures do
      files = connector.shard_files(year.shards[1], snapshot_until: year.snapshot_until)

      expect(file_tags(files)).to eq([[snapshot_until, 1, true]])
      expect(files.flat_map(&:to_a).pluck('name')).to eq(%w[c])
    end

    it 'concatenates the files of several shards in listed order', :aggregate_failures do
      files = year.shards.take_while(&:url).flat_map do |shard|
        connector.shard_files(shard, snapshot_until: year.snapshot_until)
      end

      expect(year).not_to be_complete
      expect(year.listed_shard_count).to eq(3)
      expect(file_tags(files)).to eq([[snapshot_until, 0, true], [snapshot_until, 0, true], [snapshot_until, 1, true]])
      expect(files.flat_map(&:to_a).pluck('name')).to eq(%w[a b c])
    end

    it 'raises ExpiredUrlError when a shard download answers 403' do
      stub_download('https://r2/2026/01', http_response(code: 403))

      expect { connector.shard_files(year.shards[1], snapshot_until: year.snapshot_until) }
        .to raise_error(described_class::ExpiredUrlError)
    end
  end

  describe '#supported_registries' do
    subject(:supported) { connector.supported_registries }

    def stub_supported(response)
      allow(Gitlab::HTTP).to receive(:get).with("#{base_uri}/supported", headers: auth_headers).and_return(response)
    end

    it 'keeps a registry with no published year, so its deltas still sync' do
      body = { registries: %w[conan npm], years: { conan: [], npm: [2016, 2017] } }
      stub_supported(http_response(code: 200, body: body.to_json))

      expect(supported).to eq(%w[conan npm])
    end
  end

  describe '#data_after' do
    it 'refuses the single-snapshot first sync, which this dataset does not have' do
      checkpoint = build(:pm_checkpoint, sequence: 0)

      expect { connector.data_after(checkpoint) }.to raise_error(ArgumentError, /snapshot_years/)
    end

    it 'syncs deltas through the shared contract' do
      checkpoint = build(:pm_checkpoint, sequence: 1_795_044_065)
      allow(Gitlab::HTTP).to receive(:get)
        .with("#{base_uri}/delta", query: { since: 'npm:1795044065' }, headers: auth_headers)
        .and_return(http_response(code: 200,
          body: { purl_types: { npm: [{ delta: '1795092767', signed_url: 'https://r2/d' }] } }.to_json))
      stub_download('https://r2/d', http_response(code: 200, body: 'delta'))

      expect(connector.data_after(checkpoint).to_a).to contain_exactly(
        an_object_having_attributes(sequence: 1_795_092_767, snapshot?: false)
      )
    end
  end
end
