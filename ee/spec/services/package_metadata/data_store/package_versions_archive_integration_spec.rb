# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::DataStore::PackageVersions, 'from a PDS archive', feature_category: :software_composition_analysis do
  let(:purl_type) { 'npm' }
  let(:sync_config) do
    PackageMetadata::SyncConfiguration.new('package_versions', :pds, 'https://pds.example.com', 'v3', purl_type)
  end

  def build_archive(files)
    tar = StringIO.new
    Gem::Package::TarWriter.new(tar) do |writer|
      files.each { |name, lines| writer.add_file(name, 0o644) { |io| io.write(lines.map { |l| "#{l}\n" }.join) } }
    end
    Zstd.compress(tar.string)
  end

  def line(name, version, release_date = nil)
    { name: name, version: version, release_date: release_date }.compact.to_json
  end

  def sync(files)
    reader = Gitlab::PackageMetadata::Connector::Archive::TarZstReader.new(build_archive(files))
    reader.each_entry do |entry|
      data_file = Gitlab::PackageMetadata::Connector::NdjsonDataFile.new(
        entry.io, 1_764_000_000, entry.shard_index, snapshot: true
      )
      PackageMetadata::DataObjectFabricator.new(data_file: data_file, sync_config: sync_config)
        .each_slice(2) { |slice| described_class.upsert(slice) }
    end
  end

  def stored
    PackageMetadata::PublishedVersion.order(:name, :version).pluck(:purl_type, :name, :version, :published_at)
  end

  it 'stores every version in the archive' do
    sync(
      '00/000000000.ndjson' => [line('left-pad', '1.0.0', '1442394237'), line('lodash', '4.17.21', '1613000000')],
      '01/000000000.ndjson' => [line('react', '19.0.0', '1733000000')]
    )

    expect(stored).to eq([
      ['npm', 'left-pad', '1.0.0', Time.zone.at(1442394237)],
      ['npm', 'lodash', '4.17.21', Time.zone.at(1613000000)],
      ['npm', 'react', '19.0.0', Time.zone.at(1733000000)]
    ])
  end

  context 'when a later shard repeats a version without a date' do
    it 'keeps the date from the earlier shard' do
      sync(
        '00/000000000.ndjson' => [line('left-pad', '1.0.0', '1442394237')],
        '01/000000000.ndjson' => [line('left-pad', '1.0.0')]
      )

      expect(stored).to eq([['npm', 'left-pad', '1.0.0', Time.zone.at(1442394237)]])
    end
  end

  context 'when a version is synced again' do
    before do
      sync('00/000000000.ndjson' => [line('left-pad', '1.0.0', '1442394237'), line('lodash', '4.17.21', '1613000000')])
      PackageMetadata::PublishedVersion.update_all(created_at: 2.days.ago, updated_at: 2.days.ago)
    end

    it 'updates a changed date and leaves an unchanged row alone', :aggregate_failures do
      left_pad, lodash = PackageMetadata::PublishedVersion.order(:name).to_a

      sync('00/000000000.ndjson' => [line('left-pad', '1.0.0', '1500000000'), line('lodash', '4.17.21', '1613000000')])

      expect(left_pad.reload).to have_attributes(
        published_at: Time.zone.at(1500000000), updated_at: be_within(1.minute).of(Time.current)
      )
      expect { lodash.reload }.not_to change { lodash.attributes }
    end
  end

  context 'with lines that cannot be stored' do
    it 'skips them and stores the rest of the shard', :aggregate_failures do
      expect(Gitlab::ErrorTracking).to receive(:track_exception).exactly(3).times

      sync(
        '00/000000000.ndjson' => [
          line('left-pad', '1.0.0', '1442394237'),
          line('bad-date', '1.0.0', 'soon'),
          (+%({"name":"bad-key","version":"1.0.0","na\xFFme":"x"})).force_encoding(Encoding::BINARY),
          { version: '1.0.0' }.to_json,
          line('lodash', '4.17.21', '1613000000')
        ]
      )

      expect(stored.pluck(1)).to eq(%w[left-pad lodash])
    end
  end

  context 'with a purl type that has no partition' do
    let(:purl_type) { 'golang' }

    it 'stores nothing and logs the skip', :aggregate_failures do
      expect(Gitlab::AppJsonLogger).to receive(:info).with(hash_including(
        message: 'Skipped package versions for a purl type without a partition',
        count: 1,
        purl_types: ['golang']
      ))

      sync('00/000000000.ndjson' => [line('example.com/mod', 'v1.0.0', '1442394237')])

      expect(stored).to be_empty
    end
  end

  context 'when a slice repeats a version' do
    it 'stores one row, preferring a date over none and the later of two dates' do
      sync(
        '00/000000000.ndjson' => [
          line('left-pad', '1.0.0', '1442394237'), line('left-pad', '1.0.0'),
          line('lodash', '4.17.21'), line('lodash', '4.17.21', '1613000000'),
          line('react', '19.0.0', '1733000000'), line('react', '19.0.0', '1734000000')
        ]
      )

      expect(stored).to eq([
        ['npm', 'left-pad', '1.0.0', Time.zone.at(1442394237)],
        ['npm', 'lodash', '4.17.21', Time.zone.at(1613000000)],
        ['npm', 'react', '19.0.0', Time.zone.at(1734000000)]
      ])
    end
  end

  context 'with each partitioned purl type' do
    using RSpec::Parameterized::TableSyntax

    where(:purl_type, :name) do
      'gem'   | 'rails'
      'maven' | 'org.apache.commons/commons-lang3'
      'pypi'  | 'requests'
    end

    with_them do
      it 'stores the version in that purl type partition', :aggregate_failures do
        sync('00/000000000.ndjson' => [line(name, '1.0.0', '1442394237')])

        expect(stored).to eq([[purl_type, name, '1.0.0', Time.zone.at(1442394237)]])
        expect(PackageMetadata::PublishedVersion.pluck(Arel.sql('tableoid::regclass::text'))).to eq(
          ["gitlab_partitions_static.pm_published_versions_#{PackageMetadata::PublishedVersion.purl_types[purl_type]}"]
        )
      end
    end
  end

  context 'with pypi names that differ only in case and separators' do
    let(:purl_type) { 'pypi' }

    it 'stores one row under the canonical name' do
      sync('00/000000000.ndjson' => [line('Flask_Login', '0.6.3', '1442394237'), line('flask-login', '0.6.3')])

      expect(stored).to eq([['pypi', 'flask-login', '0.6.3', Time.zone.at(1442394237)]])
    end
  end

  context 'with lines the data object or the model rejects' do
    it 'skips each one and stores the rest of the shard', :aggregate_failures do
      expect(Gitlab::ErrorTracking).to receive(:track_exception).exactly(5).times
      expect(Gitlab::AppJsonLogger).to receive(:info).with(
        hash_including(message: 'Skipped invalid package versions', count: 1)
      )

      sync(
        '00/000000000.ndjson' => [
          line('left-pad', '1.0.0', '1442394237'),
          '[1,2,3]',
          'not json',
          line("nul\u0000name", '1.0.0'),
          line('millis', '1.0.0', '1442394237000'),
          line('negative', '1.0.0', '-1'),
          line('too-long', 'v' * 513),
          line('lodash', '4.17.21', '1613000000')
        ]
      )

      expect(stored.pluck(1)).to eq(%w[left-pad lodash])
    end
  end
end
