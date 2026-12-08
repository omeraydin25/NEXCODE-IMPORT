# frozen_string_literal: true

require 'fast_spec_helper'
require 'tmpdir'

require_relative '../support/matchers/abort_matcher'
require_relative '../../scripts/coverage/split_cobertura_formatter'

load File.expand_path('../../scripts/merge-simplecov', __dir__)

RSpec.describe MergeSimplecov, feature_category: :tooling do
  let(:coverage_path) { Dir.mktmpdir }
  let(:resultset_file) { File.join(coverage_path, 'rspec-1', '.resultset.json') }
  let(:report_file) { File.join(coverage_path, 'coverage-0.xml') }

  subject(:run) { described_class.run }

  before do
    allow(SimpleCovEnvCore).to receive(:configure_profile)
    allow(SimpleCovEnvCore).to receive(:configure_formatter)
    allow(SimpleCov).to receive(:coverage_path).and_return(coverage_path)
    allow(SimpleCov).to receive(:collate)
    allow(described_class).to receive(:puts)
  end

  after do
    FileUtils.rm_rf(coverage_path)
  end

  def write_resultset
    FileUtils.mkdir_p(File.dirname(resultset_file))
    File.write(resultset_file, '{}')
  end

  context 'without resultsets' do
    it 'does not collate' do
      run

      expect(SimpleCov).not_to have_received(:collate)
    end
  end

  context 'with resultsets' do
    before do
      write_resultset
    end

    context 'when the formatter writes a Cobertura report' do
      before do
        allow(SimpleCov).to receive(:collate) { File.write(report_file, '') }
      end

      it 'collates them and keeps the report', :aggregate_failures do
        run

        expect(SimpleCov).to have_received(:collate).with([resultset_file], processes: Etc.nprocessors)
        expect(File).to exist(report_file)
      end
    end

    context 'when the formatter writes no Cobertura report' do
      it 'aborts' do
        expect { run }.to abort_execution.with_message("No Cobertura report was generated in #{coverage_path}.")
      end
    end

    context 'with a Cobertura report from an earlier run' do
      before do
        File.write(report_file, '')
      end

      it 'removes it before collating, so that it does not hide a missing report', :aggregate_failures do
        expect { run }.to abort_execution.with_message("No Cobertura report was generated in #{coverage_path}.")
        expect(File).not_to exist(report_file)
      end
    end
  end
end
