# frozen_string_literal: true

require 'fast_spec_helper'
require 'fileutils'
require 'tmpdir'

require_relative '../../support/helpers/test_env'

RSpec.describe TestEnv, feature_category: :gitaly do
  describe '.setup_gitaly' do
    let(:tmpdir) { Dir.mktmpdir }
    let(:install_dir) { File.join(tmpdir, 'gitaly') }

    before do
      FileUtils.mkdir_p(install_dir)

      allow(GitalySetup).to receive_messages(
        gitaly_dir: install_dir,
        storage_path: File.join(install_dir, 'storage')
      )
      allow(GitalySetup).to receive(:setup_gitaly)
      allow(Gitlab::GitalyClient).to receive(:expected_server_version).and_return('abc123')

      allow(described_class).to receive_messages(ci?: false, component_needs_update?: true, system: true)
      allow(described_class).to receive(:puts)
    end

    after do
      FileUtils.rm_rf(tmpdir)
    end

    shared_examples 'cleans up a failed Gitaly build' do
      it 'exits with status 1' do
        expect { described_class.setup_gitaly }.to raise_error(SystemExit) do |error|
          expect(error.status).to eq(1)
        end
      end

      it 'removes the clone so later runs can rebuild it' do
        expect { described_class.setup_gitaly }.to raise_error(SystemExit)

        expect(File).not_to exist(install_dir)
      end

      it 'does not write Gitaly config after the failed build' do
        expect { described_class.setup_gitaly }.to raise_error(SystemExit)

        expect(GitalySetup).not_to have_received(:setup_gitaly)
      end

      it 'prints the original error message' do
        expect { described_class.setup_gitaly }.to raise_error(SystemExit)

        expect(described_class).to have_received(:puts).with(build_error.message)
      end
    end

    context 'when the Gitaly build fails' do
      let(:build_error) { RuntimeError.new('Command failed with exit 2: make') }

      before do
        allow(GitalySetup).to receive(:build_gitaly).and_raise(build_error)
      end

      it_behaves_like 'cleans up a failed Gitaly build'
    end

    context 'when make is not on PATH' do
      let(:build_error) { Errno::ENOENT.new('make') }

      before do
        allow(GitalySetup).to receive(:build_gitaly).and_raise(build_error)
      end

      it_behaves_like 'cleans up a failed Gitaly build'
    end

    context 'when the Gitaly build succeeds' do
      before do
        allow(GitalySetup).to receive(:build_gitaly)
      end

      it 'keeps the clone and writes config' do
        described_class.setup_gitaly

        expect(File).to exist(install_dir)
        expect(GitalySetup).to have_received(:setup_gitaly)
      end
    end
  end
end
