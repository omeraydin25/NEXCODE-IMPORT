# frozen_string_literal: true

# A fake PDS for the package versions sync. It serves /supported, /all, /delta and the signed-URL
# downloads from `pds_years` and `pds_deltas`, with real .tar.zst archives built from NDJSON lines.
RSpec.shared_context 'with a fake package versions PDS' do
  let(:pds_base) { 'https://pds.example/v1/package_versions' }
  let(:lease) { instance_double(Gitlab::ExclusiveLease, ttl: 1.hour.to_i) }
  let(:signal) { instance_double(PackageMetadata::StopSignal) }

  let(:supported_registries) { %w[npm pypi rubygem maven] }
  let(:pds_years) { {} }
  let(:pds_not_published) { {} }
  let(:pds_deltas) { {} }
  let(:all_answers) { {} }
  let(:expired_urls) { Set.new }
  let(:pds_calls) { Hash.new { |hash, key| hash[key] = [] } }

  before do
    allow(Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)
    stub_env('PM_SYNC_IN_DEV', 'true')
    allow(CloudConnector).to receive(:headers).with(nil).and_return({})
    allow(CloudConnector::Tokens).to receive(:get)
      .with(unit_primitive: :package_versions, resource: :instance).and_return('test-ijwt')
    allow(PackageMetadata::StopSignal).to receive(:new).and_return(signal)
    allow(Gitlab::HTTP).to receive(:get) { |url, **options| fake_pds(url, options) }
  end

  # @param downloads_budget [Integer, nil] archives the run may download before its time is up
  def run_sync(downloads_budget: nil)
    start = downloads.size
    allow(signal).to receive(:stop?) { downloads_budget.present? && downloads.size - start >= downloads_budget }

    PackageMetadata::PackageVersionSyncService.execute(lease: lease)
  end

  def version_line(name, version, release_date)
    { name: name, version: version, release_date: release_date.to_s }.to_json
  end

  # @param files [Array<Array<String>>] the NDJSON lines of each file, in archive order
  def tar_zst(files)
    tar = StringIO.new
    Gem::Package::TarWriter.new(tar) do |writer|
      files.each_with_index do |lines, index|
        writer.add_file(format('%09d.ndjson', index), 0o644) { |io| io.write(lines.map { |line| "#{line}\n" }.join) }
      end
    end
    Zstd.compress(tar.string)
  end

  def shard(index, *lines, url: :generated, files: [lines])
    { shard: format('%02x', index), files: files, url: url }
  end

  def year_entry(year, snapshot_until, shards)
    { year: year, until: snapshot_until, shards: shards }
  end

  def shard_url(registry_id, year, snapshot_until, shard)
    "https://r2.example/#{registry_id}/#{year}/#{snapshot_until}/#{shard[:shard]}.tar.zst"
  end

  def delta_url(registry_id, delta)
    "https://r2.example/#{registry_id}/deltas/#{delta}.tar.zst"
  end

  def downloads
    pds_calls[:download]
  end

  def all_calls(registry_id)
    pds_calls[:all].select { |query| query[:purl_type] == registry_id }
  end

  def fake_pds(url, options)
    if url.end_with?('/supported')
      http_response(200, { registries: supported_registries }.to_json)
    elsif url.end_with?('/all')
      all_response(options.fetch(:query))
    elsif url.end_with?('/delta')
      delta_response(options.fetch(:query).fetch(:since))
    else
      download_response(url)
    end
  end

  def all_response(query)
    pds_calls[:all] << query
    registry_id = query.fetch(:purl_type)
    answer = all_answers[registry_id]
    return answer.call if answer

    range = query.fetch(:start_year)..query.fetch(:end_year, 9999)
    years = Array.wrap(pds_years[registry_id]).select { |entry| range.cover?(entry[:year]) }.map do |entry|
      shards = entry[:shards].map do |shard|
        url = shard[:url] == :generated ? shard_url(registry_id, entry[:year], entry[:until], shard) : shard[:url]
        { shard: shard[:shard], signed_url: url }.compact
      end
      { year: entry[:year], until: entry[:until], shards: shards }
    end

    not_published = Array.wrap(pds_not_published[registry_id]).select { |year| range.cover?(year) }
    http_response(200, { years: years, not_published: not_published }.to_json)
  end

  def delta_response(since)
    pds_calls[:delta] << since
    purl_types = Array.wrap(since).to_h do |pair|
      registry_id, cursor = pair.split(':')
      entries = Array.wrap(pds_deltas[registry_id]).select { |delta| delta[:delta] > cursor.to_i }.first(20)
      listed = entries.map { |delta| { delta: delta[:delta].to_s, signed_url: delta_url(registry_id, delta[:delta]) } }
      [registry_id, listed]
    end

    http_response(200, { purl_types: purl_types }.to_json)
  end

  def download_response(url)
    downloads << url
    return http_response(403, 'expired') if expired_urls.delete?(url)

    http_response(200, tar_zst(archive_files(url)))
  end

  def archive_files(url)
    pds_years.each do |registry_id, entries|
      entries.each do |entry|
        entry[:shards].each do |shard|
          return shard[:files] if shard_url(registry_id, entry[:year], entry[:until], shard) == url
        end
      end
    end

    pds_deltas.each do |registry_id, deltas|
      deltas.each { |delta| return [delta[:lines]] if delta_url(registry_id, delta[:delta]) == url }
    end

    raise ArgumentError, "the fake PDS has no archive at #{url}"
  end

  def http_response(code, body, headers: {})
    instance_double(HTTParty::Response, code: code, success?: code.between?(200, 299), body: body, headers: headers)
  end

  def package_version_config(purl_type)
    PackageMetadata::SyncConfiguration.new('package_versions', :pds, pds_base, 'v3', purl_type)
  end

  def stub_registries(*purl_types)
    allow(PackageMetadata::SyncConfiguration).to receive(:configs_for)
      .with('package_versions').and_return(purl_types.map { |purl_type| package_version_config(purl_type) })
  end

  def year_states(purl_type = 'npm')
    PackageMetadata::SnapshotYear.for_registry('package_versions', purl_type).order(:year).pluck(:year, :state).to_h
  end

  def cursor(purl_type = 'npm')
    PackageMetadata::Checkpoint.find_by(data_type: 'package_versions', version_format: 'v3', purl_type: purl_type)
  end

  def stored_versions(purl_type = 'npm')
    PackageMetadata::PublishedVersion.where(purl_type: purl_type).order(:name, :version).pluck(:name, :version)
  end

  # @param purl_type [String] the registry to read
  # @return [Hash{Array(String, String) => Integer}] each stored version's publish date
  def stored_dates(purl_type = 'npm')
    PackageMetadata::PublishedVersion.where(purl_type: purl_type).order(:name, :version)
      .pluck(:name, :version, :published_at).to_h { |name, version, at| [[name, version], at.to_i] }
  end
end
