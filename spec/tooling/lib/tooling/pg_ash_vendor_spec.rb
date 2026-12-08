# frozen_string_literal: true

require 'fast_spec_helper'
require 'digest'
require 'fileutils'
require 'open3'
require 'tmpdir'

require_relative '../../../../tooling/lib/tooling/pg_ash_vendor'

RSpec.describe Tooling::PgAshVendor, feature_category: :database do
  subject(:vendor) do
    described_class.new(tag: tag, upstream: upstream, root: root, published_checksum: published_checksum,
      require_published_checksum: require_published_checksum)
  end

  let(:tag) { 'v2.0-rc9' }
  let(:published_checksum) { Digest::SHA256.hexdigest(script) }
  let(:require_published_checksum) { true }
  let(:upstream) { Dir.mktmpdir('pg_ash_upstream') }
  let(:root) { Dir.mktmpdir('gitlab') }

  let(:script) do
    <<~SQL
      /*
       * pg_ash: Active Session History for Postgres
       * Version: 2.0 rc 9
       */
      \\set ON_ERROR_STOP on
      begin;
      create table if not exists ash.config (
        version                    text not null default '2.0-rc9',
        singleton                  boolean
      );
      update ash.config set version = '2.0-rc9' where singleton;
      alter table ash.config alter column version set default '2.0-rc9';
      commit;
    SQL
  end

  let(:readme) do
    <<~MARKDOWN
      ## Provenance

      - **Pinned commit:** `083e9c163965c5c8175a16c6d172609898c7291c` (2026-07-29)
      - **Version:** 2.0 beta 1
      - **License:** Apache-2.0 (see `LICENSE`)
    MARKDOWN
  end

  let(:constant) do
    <<~RUBY
      module Gitlab
        module Database
          module PgAsh
            VENDORED_VERSION = '2.0-beta1'
          end
        end
      end
    RUBY
  end

  before do
    git(upstream, 'init', '--quiet')
    write_files(upstream, 'sql/ash-install.sql' => script, 'LICENSE' => "Apache License, 2.0\n")
    commit_all(upstream)
    git(upstream, 'tag', '--annotate', '--message', 'Release', 'v2.0-rc9')

    git(root, 'init', '--quiet')
    write_files(root,
      described_class::SCRIPT_PATH => "-- pg_ash 2.0-beta1\n",
      described_class::LICENSE_PATH => "Apache License\n",
      described_class::README_PATH => readme,
      described_class::CONSTANT_PATH => constant)
    commit_all(root)
  end

  after do
    FileUtils.rm_rf([upstream, root])
  end

  def git(dir, *args)
    output, status = Open3.capture2e('git', '-C', dir, '-c', 'user.name=Test', '-c', 'user.email=test@example.com',
      '-c', 'commit.gpgsign=false', '-c', 'tag.gpgsign=false', *args)
    raise output unless status.success?

    output
  end

  def write_files(dir, files)
    files.each do |path, content|
      FileUtils.mkdir_p(File.dirname(File.join(dir, path)))
      File.write(File.join(dir, path), content)
    end
  end

  def commit_all(dir)
    git(dir, 'add', '--all')
    git(dir, 'commit', '--quiet', '--message', 'Commit')
  end

  def read(path)
    File.read(File.join(root, path))
  end

  def changed_files
    git(root, 'status', '--porcelain')
  end

  describe '#execute' do
    let(:commit) { git(upstream, 'rev-parse', 'v2.0-rc9^{commit}').strip }
    let(:commit_date) { git(upstream, 'show', '--no-patch', '--format=%cs', commit).strip }

    it 'copies the release from the commit the tag points to and records it', :aggregate_failures do
      expect(vendor.execute).to include(version: '2.0-rc9', commit: commit, checksum_verified: true)

      expect(read(described_class::SCRIPT_PATH)).to eq(script)
      expect(read(described_class::LICENSE_PATH)).to eq("Apache License, 2.0\n")
      expect(read(described_class::CONSTANT_PATH)).to include("      VENDORED_VERSION = '2.0-rc9'\n")
      expect(read(described_class::README_PATH)).to include(<<~MARKDOWN)
        - **Pinned tag:** `v2.0-rc9`, commit `#{commit}` (#{commit_date})
        - **Version:** 2.0-rc9
        - **License:** Apache-2.0 (see `LICENSE`)
      MARKDOWN
    end

    it 'changes nothing when run again for the same release' do
      vendor.execute
      commit_all(root)

      vendor.execute

      expect(changed_files).to be_empty
    end

    context 'when the release notes publish another checksum' do
      let(:published_checksum) { 'f' * 64 }

      it 'stops before writing anything', :aggregate_failures do
        expect { vendor.execute }.to raise_error(described_class::Error, /the release notes publish f{64}/)
        expect(changed_files).to be_empty
      end
    end

    context 'when the release notes publish no checksum' do
      let(:published_checksum) { nil }

      it 'stops before writing anything', :aggregate_failures do
        expect { vendor.execute }.to raise_error(described_class::Error, /--without-published-checksum/)
        expect(changed_files).to be_empty
      end

      context 'when told to vendor without one' do
        let(:require_published_checksum) { false }

        it 'vendors the release and reports the checksum as not verified', :aggregate_failures do
          expect(vendor.execute).to include(checksum_verified: false)
          expect(read(described_class::SCRIPT_PATH)).to eq(script)
        end
      end
    end

    context 'when the tag does not match the stamped version' do
      let(:tag) { 'v2.0-rc8' }

      before do
        git(upstream, 'tag', 'v2.0-rc8')
      end

      it 'stops before writing anything', :aggregate_failures do
        expect { vendor.execute }.to raise_error(described_class::Error, /expected the tag to be v2\.0-rc9/)
        expect(changed_files).to be_empty
      end
    end

    context 'when only a branch has the name of the tag' do
      let(:tag) { 'v2.0-rc8' }

      before do
        git(upstream, 'branch', 'v2.0-rc8')
      end

      it 'stops before writing anything', :aggregate_failures do
        expect { vendor.execute }.to raise_error(described_class::Error, %r{refs/tags/v2\.0-rc8})
        expect(changed_files).to be_empty
      end
    end

    context 'when the README has no pinned line' do
      let(:readme) { super().sub(/^- \*\*Pinned commit.+\n/, '') }

      it 'stops before writing anything', :aggregate_failures do
        expect { vendor.execute }.to raise_error(described_class::Error, /expected one line matching/)
        expect(changed_files).to be_empty
      end
    end

    context 'when the version stamps disagree' do
      let(:script) { super().sub("set version = '2.0-rc9'", "set version = '2.0-rc8'") }

      it 'stops before writing anything', :aggregate_failures do
        expect { vendor.execute }.to raise_error(described_class::Error, /version stamps disagree/)
        expect(changed_files).to be_empty
      end
    end

    context 'when the script has a psql command GitLab cannot run' do
      let(:script) { super().sub("begin;\n", "\\ir other.sql\nbegin;\n") }

      it 'stops before writing anything', :aggregate_failures do
        expect { vendor.execute }.to raise_error(described_class::Error, /cannot run: \\ir other\.sql/)
        expect(changed_files).to be_empty
      end
    end

    context 'when a vendored file has uncommitted changes' do
      before do
        File.write(File.join(root, described_class::README_PATH), "edited\n")
      end

      it 'stops before writing anything', :aggregate_failures do
        expect { vendor.execute }.to raise_error(described_class::Error, /Commit or discard/)
        expect(changed_files).to eq(" M #{described_class::README_PATH}\n")
      end
    end
  end

  describe '.published_checksum' do
    let(:notes) { "- **Fresh install:** `\\i sql/ash-install.sql` (SHA-256: `#{'a' * 64}`)" }
    let(:response) { Net::HTTPOK.new('1.1', '200', 'OK') }

    before do
      allow(response).to receive(:body).and_return({ body: notes }.to_json)
      allow(Net::HTTP).to receive(:get_response)
        .with(URI('https://api.github.com/repos/NikolayS/pg_ash/releases/tags/v2.0-rc9'))
        .and_return(response)
    end

    it 'reads the checksum from the release notes of the tag' do
      expect(described_class.published_checksum('v2.0-rc9')).to eq('a' * 64)
    end

    context 'when the release notes cannot be read' do
      let(:response) { Net::HTTPForbidden.new('1.1', '403', 'Forbidden') }

      it 'raises' do
        expect { described_class.published_checksum('v2.0-rc9') }
          .to raise_error(described_class::Error, /Could not read the release notes of v2\.0-rc9: HTTP 403/)
      end
    end
  end

  describe '.checksum_from_release_notes' do
    it 'reads the checksum published for sql/ash-install.sql' do
      notes = "- **Fresh install:** `\\i sql/ash-install.sql` (SHA-256: `#{'a' * 64}`)\n"

      expect(described_class.checksum_from_release_notes(notes)).to eq('a' * 64)
    end

    it 'ignores a checksum published for another file' do
      notes = "- **Upgrade:** `\\i sql/migrations/ash-1.5-to-2.0.sql` (SHA-256: `#{'a' * 64}`)\n"

      expect(described_class.checksum_from_release_notes(notes)).to be_nil
    end

    it 'ignores a checksum published for a path that ends like the script' do
      notes = "- **Legacy:** `\\i legacy/sql/ash-install.sql` (SHA-256: `#{'a' * 64}`)\n"

      expect(described_class.checksum_from_release_notes(notes)).to be_nil
    end
  end
end
