# frozen_string_literal: true

require 'fast_spec_helper'
require_relative '../../../../../tooling/lib/tooling/predictive_tests/local_rspec_runner'

RSpec.describe Tooling::PredictiveTests::LocalRspecRunner, feature_category: :tooling do
  subject(:runner) { described_class.new(force: force, max_runtime: 300) }

  let(:force) { true }
  let(:specs) { %w[spec/first_spec.rb spec/second_spec.rb] }
  let(:status) { instance_double(Process::Status, success?: true) }
  let(:tasks) { [] }

  before do
    allow(runner).to receive(:puts)
    allow(runner).to receive(:print)
    allow(runner).to receive(:capture)
      .with('git', 'diff', 'HEAD', '--name-only', '-z').and_return("lib/local.rb\0")
    allow(runner).to receive(:capture)
      .with('git', 'diff', 'origin/master...HEAD', '--name-only', '-z').and_return("lib/branch.rb\0")
    allow(runner).to receive(:capture).with(
      RbConfig.ruby, 'tooling/bin/predictive_tests',
      '--with-crystalball-mappings', '--with-frontend-fixture-mappings',
      '--mapping-type', 'described_class', '--changed-files', 'lib/local.rb lib/branch.rb'
    ).and_return(specs.join(' '))
    allow(File).to receive(:file?).and_call_original
    allow(File).to receive(:read).and_call_original
    specs.each do |spec|
      allow(File).to receive(:file?).with(spec).and_return(true)
      allow(File).to receive(:read).with(spec).and_return("require 'fast_spec_helper'")
    end
    allow(Open3).to receive(:capture3).with('mise', 'tasks', 'ls', '--json')
      .and_return([tasks.to_json, '', status])
    allow(runner).to receive_messages(knapsack_report: specs.index_with { |_spec| 10 }, system: true)
  end

  describe '#capture' do
    before do
      allow(runner).to receive(:capture).and_call_original
      allow(Open3).to receive(:capture3).with('git', 'status').and_return(['output', 'error', status])
    end

    it 'returns stdout when the command succeeds' do
      expect(runner.send(:capture, 'git', 'status')).to eq('output')
    end

    context 'when the command fails' do
      let(:status) { instance_double(Process::Status, success?: false) }

      it 'raises with the command, stderr, and stdout' do
        expect { runner.send(:capture, 'git', 'status') }
          .to raise_error(RuntimeError, "git status failed: error\noutput")
      end
    end
  end

  describe '#knapsack_report' do
    let(:http) { instance_double(Net::HTTP) }
    let(:response) { instance_double(Net::HTTPSuccess, value: nil, body: body) }
    let(:body) { '{"spec/first_spec.rb":12.5}' }

    before do
      allow(runner).to receive(:knapsack_report).and_call_original
      allow(Net::HTTP).to receive(:start)
        .with('gitlab-org.gitlab.io', 443, use_ssl: true, open_timeout: 10, read_timeout: 10)
        .and_yield(http)
      allow(http).to receive(:get).with('/gitlab/knapsack/report-master.json').and_return(response)
    end

    it 'returns the parsed runtime report' do
      expect(runner.send(:knapsack_report)).to eq('spec/first_spec.rb' => 12.5)
    end

    context 'when the request times out' do
      before do
        allow(Net::HTTP).to receive(:start).and_raise(Net::OpenTimeout, 'execution expired')
      end

      it 'warns and returns an empty report', :aggregate_failures do
        expect(runner).to receive(:warn)
          .with('Knapsack report unavailable; cannot enforce --max-rspec-runtime: execution expired')

        expect(runner.send(:knapsack_report)).to eq({})
      end
    end

    context 'when the server returns an HTTP error' do
      let(:response) { Net::HTTPServiceUnavailable.new('1.1', '503', 'Service Unavailable') }

      it 'warns and returns an empty report', :aggregate_failures do
        expect(runner).to receive(:warn)
          .with('Knapsack report unavailable; cannot enforce --max-rspec-runtime: 503 "Service Unavailable"')

        expect(runner.send(:knapsack_report)).to eq({})
      end
    end

    context 'when the response is not valid JSON' do
      let(:body) { 'not JSON' }

      it 'warns and returns an empty report', :aggregate_failures do
        expect(runner).to receive(:warn)
          .with(a_string_starting_with('Knapsack report unavailable; cannot enforce --max-rspec-runtime: '))

        expect(runner.send(:knapsack_report)).to eq({})
      end
    end
  end

  describe '#execute', :aggregate_failures do
    it 'combines local and branch changes and runs predicted specs with bundle' do
      expect(runner).to receive(:system).with('bundle', 'exec', 'rspec', *specs).and_return(true)

      expect(runner.execute).to be(true)
    end

    context 'when the gitlab:rspec task is available' do
      let(:tasks) { [{ name: 'gitlab:rspec' }] }

      it 'uses the mise task' do
        expect(runner).to receive(:system).with('mise', 'run', 'gitlab:rspec', '--', *specs).and_return(true)

        expect(runner.execute).to be(true)
      end

      it 'reports failure without retrying with bundle' do
        expect(runner).to receive(:system).with('mise', 'run', 'gitlab:rspec', '--', *specs).and_return(false)

        expect(runner.execute).to be(false)
      end
    end

    it 'falls back to bundle when mise is not installed' do
      allow(Open3).to receive(:capture3).with('mise', 'tasks', 'ls', '--json').and_raise(Errno::ENOENT)
      expect(runner).to receive(:system).with('bundle', 'exec', 'rspec', *specs).and_return(true)

      expect(runner.execute).to be(true)
    end

    it 'falls back to bundle when mise cannot list tasks' do
      allow(status).to receive(:success?).and_return(false)
      expect(runner).to receive(:system).with('bundle', 'exec', 'rspec', *specs).and_return(true)

      expect(runner.execute).to be(true)
    end

    it 'requires spec_helper when any spec does not use fast_spec_helper' do
      allow(File).to receive(:read).with(specs.last).and_return('')
      expect(runner).to receive(:system).with('bundle', 'exec', 'rspec', '-r', 'spec_helper', *specs)
        .and_return(true)

      expect(runner.execute).to be(true)
    end

    it 'drops slowest specs first to fit the runtime budget' do
      allow(runner).to receive(:knapsack_report).and_return(specs.first => 301, specs.last => 10)
      expect(runner).to receive(:system).with('bundle', 'exec', 'rspec', specs.last).and_return(true)

      expect(runner.execute).to be(true)
    end

    it 'charges unknown specs the median runtime' do
      allow(runner).to receive(:knapsack_report).and_return('other_spec.rb' => 310)
      expect(runner).not_to receive(:system)

      expect(runner.execute).to be(true)
    end

    it 'runs all selected specs when the runtime report is unavailable' do
      allow(runner).to receive(:knapsack_report).and_return({})
      expect(runner).to receive(:system).with('bundle', 'exec', 'rspec', *specs).and_return(true)

      expect(runner.execute).to be(true)
    end

    it 'does not run the full suite when no specs match' do
      allow(runner).to receive(:capture).with(
        RbConfig.ruby, 'tooling/bin/predictive_tests',
        '--with-crystalball-mappings', '--with-frontend-fixture-mappings',
        '--mapping-type', 'described_class', '--changed-files', 'lib/local.rb lib/branch.rb'
      ).and_return('')
      expect(runner).not_to receive(:system)

      expect(runner.execute).to be(true)
    end

    it 'skips prediction when there are no changes' do
      allow(runner).to receive(:changed_files).and_return([])
      expect(runner).not_to receive(:system)

      expect(runner.execute).to be(true)
    end

    context 'when confirmation is required' do
      let(:force) { false }

      before do
        allow(runner).to receive(:knapsack_report).and_return(specs.index_with { |_spec| 20 })
      end

      it 'skips tests when the user declines' do
        allow($stdin).to receive(:gets).and_return("n\n")
        expect(runner).not_to receive(:system)

        expect(runner.execute).to be(true)
      end

      it 'runs tests when the user confirms' do
        allow($stdin).to receive(:gets).and_return("yes\n")
        expect(runner).to receive(:system).with('bundle', 'exec', 'rspec', *specs).and_return(true)

        expect(runner.execute).to be(true)
      end
    end
  end
end
