# frozen_string_literal: true

require 'fast_spec_helper'
require 'open3'
require 'tmpdir'

RSpec.describe 'retry_failed_rspec_examples', feature_category: :tooling do
  let(:tmp_dir) { Dir.mktmpdir }
  let(:root) { File.expand_path('../../..', __dir__) }

  after do
    FileUtils.rm_rf(tmp_dir)
  end

  def retry_with(last_run_results)
    File.write(File.join(tmp_dir, 'examples.txt'), last_run_results)

    _, _, status = Open3.capture3(
      { 'CI_PROJECT_DIR' => tmp_dir, 'GLCI_OTEL_ENDPOINT' => nil },
      'bash', '-c', <<~SH, chdir: tmp_dir
        set -eo pipefail
        . '#{root}/scripts/utils.sh'
        . '#{root}/scripts/rspec_helpers.sh'
        echoinfo() { :; }
        echosuccess() { :; }
        echoerr() { :; }
        RETRY_FAILED_TESTS_IN_NEW_PROCESS=true
        RSPEC_LAST_RUN_RESULTS_FILE=examples.txt
        RSPEC_RETRIED_TESTS_REPORT_PATH=retried.txt
        CI_JOB_ID=2
        KNAPSACK_TEST_FILE_PATTERN='spec/{,**/}*_spec.rb'
        install_junit_merge_gem() { :; }
        rspec_simple_job() { echo "$1" > rspec_opts.txt; }
        junit_merge() { :; }
        warn_on_successfully_retried_test() { :; }
        mkdir scripts
        printf '#!/bin/sh\\nexit 0\\n' > scripts/merge-reports
        chmod +x scripts/merge-reports
        retry_failed_rspec_examples 1
      SH
    )

    expect(status.exitstatus).to eq(0)

    File.read(File.join(tmp_dir, 'rspec_opts.txt')).split
  end

  it 'passes only the files of the failed examples' do
    rspec_opts = retry_with(<<~TXT)
      example_id                            | status | run_time        |
      ------------------------------------- | ------ | --------------- |
      ./spec/models/user_spec.rb[1:2:3]     | failed | 0.1 seconds     |
      ./spec/models/user_spec.rb[1:4]       | failed | 0.1 seconds     |
      ./spec/models/project_spec.rb[1:1]    | passed | 0.1 seconds     |
      ./ee/spec/models/ee/user_spec.rb[1:1] | failed | 0.1 seconds     |
    TXT

    expect(rspec_opts).to eq(%w[--only-failures ./ee/spec/models/ee/user_spec.rb ./spec/models/user_spec.rb])
  end

  it 'falls back to the file pattern when no failed example has an ID' do
    rspec_opts = retry_with("example failed\n")

    expect(rspec_opts).to eq(['--only-failures', '--pattern', '"spec/{,**/}*_spec.rb"'])
  end
end
