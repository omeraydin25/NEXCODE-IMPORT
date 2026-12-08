# frozen_string_literal: true

require 'fast_spec_helper'
require 'open3'
require 'tmpdir'

RSpec.describe 'File based selection in scripts/rspec_helpers.sh', feature_category: :tooling do
  let(:root) { File.expand_path('../../..', __dir__) }
  let(:enabled_inputs) do
    { flag: 'true', test_level: 'unit_a', labels: 'backend', file_content: 'spec/a_spec.rb' }
  end

  around do |example|
    Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
  end

  def selection_enabled?(flag:, test_level:, labels:, file_content:)
    FileUtils.rm_f('selection.txt')
    File.write('selection.txt', file_content) if file_content

    env = {
      'GLCI_FILE_BASED_RSPEC_SELECTION_ENABLED' => flag,
      'CI_MERGE_REQUEST_LABELS' => labels,
      'GLCI_FILE_BASED_RSPEC_TESTS_PATH' => 'selection.txt'
    }
    _, _, status = Open3.capture3(env, 'bash', '-c', <<~SH)
      . '#{root}/scripts/utils.sh'
      . '#{root}/scripts/rspec_helpers.sh'
      file_based_selection_enabled '#{test_level}'
    SH

    status.success?
  end

  # Each negative case below changes one input of this passing setup.
  it 'runs only the selection when every condition holds' do
    expect(selection_enabled?(**enabled_inputs)).to be(true)
  end

  where(:case_name, :override) do
    [
      ['the flag is unset', { flag: nil }],
      ['the flag is not lowercase true', { flag: 'True' }],
      ['the job runs system specs', { test_level: 'system' }],
      ['the job runs migration specs', { test_level: 'migration' }],
      ['the MR has only the run-all-rspec label', { labels: 'pipeline:run-all-rspec' }],
      ['the MR has the run-all-rspec label among others', { labels: 'backend,pipeline:run-all-rspec,bug' }],
      ['the selection file is empty', { file_content: '' }],
      ['the selection file is missing', { file_content: nil }]
    ]
  end

  with_them do
    it 'runs the full suite' do
      expect(selection_enabled?(**enabled_inputs, **override)).to be(false)
    end
  end

  describe 'rspec_parallelized_job' do
    # @note Stand-ins replace Ruby, Knapsack and RSpec, and record the parallel_rspec command.
    def parallel_rspec_command(flag:)
      File.write('selection.txt', 'spec/a_spec.rb')

      env = {
        'GLCI_FILE_BASED_RSPEC_SELECTION_ENABLED' => flag,
        'GLCI_FILE_BASED_RSPEC_TESTS_PATH' => 'selection.txt',
        'CI_JOB_NAME' => 'rspec unit-a pg17 1/2',
        'CI_PROJECT_ID' => '1',
        'CI_JOB_ID' => '2',
        'KNAPSACK_RSPEC_SUITE_REPORT_PATH' => 'knapsack.json',
        'FLAKY_RSPEC_SUITE_REPORT_PATH' => 'flaky.json',
        'CI_MERGE_REQUEST_LABELS' => '',
        'GLCI_PREDICTIVE_RSPEC_TESTS_MAPPING_ENABLED' => nil
      }
      Open3.capture3(env, 'bash', '-c', <<~SH)
        . '#{root}/scripts/utils.sh'
        . '#{root}/scripts/rspec_helpers.sh'
        ruby() { echo spec; }
        rspec_args() { :; }
        debug_rspec_variables() { :; }
        debug_shell_options() { :; }
        otel_span() { echo "$*" > command.txt; }
        handle_retry_rspec_in_new_process() { exit "$1"; }
        rspec_parallelized_job
      SH

      File.read('command.txt')
    end

    it 'passes the selection file to parallel_rspec' do
      expect(parallel_rspec_command(flag: 'true')).to include('tooling/bin/parallel_rspec', '--filter selection.txt')
    end

    it 'runs the full suite when the flag is unset' do
      command = parallel_rspec_command(flag: nil)

      expect(command).to include('tooling/bin/parallel_rspec')
      expect(command).not_to include('--filter')
    end
  end
end
