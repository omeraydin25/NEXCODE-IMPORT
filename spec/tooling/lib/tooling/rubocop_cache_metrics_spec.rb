# frozen_string_literal: true

require 'fast_spec_helper'
require 'json'
require 'tmpdir'
require 'fileutils'

require_relative '../../../../tooling/lib/tooling/rubocop_cache_metrics'

RSpec.describe Tooling::RubocopCacheMetrics, :aggregate_failures, feature_category: :tooling do
  subject(:metrics) { described_class.new(env: env) }

  let(:env) do
    {
      'CI_JOB_ID' => '42',
      'CI_JOB_NAME' => 'rubocop',
      'CI_PIPELINE_ID' => '99',
      'CI_PROJECT_PATH' => 'gitlab-org/gitlab',
      'CI_COMMIT_REF_NAME' => 'feature',
      'CI_MERGE_REQUEST_IID' => '7',
      'CI_JOB_STATUS' => 'success',
      'GLCI_OBSERVER_AUTH_TOKEN' => 'secret',
      'GLCI_OBSERVER_URL' => 'https://observer.example.com'
    }
  end

  let(:response) { instance_double(Net::HTTPResponse, code: '200') }
  let(:http) { instance_double(Net::HTTP, :use_ssl= => nil, :open_timeout= => nil, :read_timeout= => nil, request: response) }
  let(:success) { instance_double(Process::Status, success?: true) }
  let(:started_at) { Time.utc(2026, 12, 3, 8, 0, 0) }

  around do |example|
    Dir.mktmpdir('rubocop-cache-metrics') { |dir| Dir.chdir(dir) { example.run } }
  end

  before do
    FileUtils.mkdir_p('tmp/rubocop_cache/src1/ctx1')
    File.write('tmp/rubocop_target_files.txt', 'app/a.rb lib/b.rake tooling/bin/foo doc/c.md')
    allow(Net::HTTP).to receive(:new).and_return(http)
    allow(Open3).to receive(:capture2).and_return(["app/a.rb\nlib/b.rake\ntooling/bin/foo\n", success])
  end

  def touch_started_at
    File.write('tmp/rubocop_run_started_at', '')
    File.utime(started_at, started_at, 'tmp/rubocop_run_started_at')
  end

  def write_cache_file(name, mtime)
    File.write("tmp/rubocop_cache/src1/ctx1/#{name}", '')
    File.utime(mtime, mtime, "tmp/rubocop_cache/src1/ctx1/#{name}")
  end

  def posted_row
    row = nil
    # rubocop:disable Gitlab/Json -- no Rails environment in this spec
    expect(http).to have_received(:request) { |request| row = JSON.parse(request.body)['steps'].first }
    # rubocop:enable Gitlab/Json
    row
  end

  describe '#execute' do
    context 'when RuboCop did not start' do
      it 'posts nothing' do
        expect { metrics.execute }.to output(/skipped/).to_stdout
        expect(http).not_to have_received(:request)
      end
    end

    context 'when a merge request run has no target files' do
      before do
        touch_started_at
        File.write('tmp/rubocop_target_files.txt', '')
      end

      it 'posts nothing' do
        expect { metrics.execute }.to output(/skipped/).to_stdout
        expect(http).not_to have_received(:request)
      end
    end

    context 'when a merge request run inspected changed files' do
      before do
        touch_started_at
        write_cache_file('old', started_at - 60)
        write_cache_file('new', started_at + 1)
      end

      it 'posts the row with cache attributes' do
        expect { metrics.execute }.to output(/HTTP 200/).to_stdout

        expect(Open3).to have_received(:capture2).with(
          'bundle', 'exec', 'rubocop', '--force-exclusion', '--list-target-files',
          'app/a.rb', 'lib/b.rake', 'tooling/bin/foo', 'doc/c.md'
        )
        expect(posted_row).to include(
          'step' => 'rubocop',
          'started_at' => '2026-12-03T08:00:00Z',
          'attributes' => include(
            'job_id' => '42', 'pipeline_id' => '99', 'project_path' => 'gitlab-org/gitlab', 'ref' => 'feature',
            'job_status' => 'success', 'mode' => 'changed_files', 'cache_present' => 'true',
            'source_checksum' => 'src1',
            'context_checksum' => 'ctx1', 'files_total' => '2', 'files_written' => '1', 'files_restored' => '1',
            'files_inspected' => '3'
          )
        )
      end
    end

    context 'when an older, larger group holds nothing written in this run' do
      before do
        touch_started_at
        write_cache_file('new', started_at + 1)
        FileUtils.mkdir_p('tmp/rubocop_cache/old_src/old_ctx')
        %w[a b c].each do |name|
          path = "tmp/rubocop_cache/old_src/old_ctx/#{name}"
          File.write(path, '')
          File.utime(started_at - 60, started_at - 60, path)
        end
      end

      it 'reports the group written to, with totals over all groups' do
        expect { metrics.execute }.to output(/HTTP 200/).to_stdout

        expect(posted_row['attributes']).to include(
          'source_checksum' => 'src1', 'context_checksum' => 'ctx1',
          'files_total' => '4', 'files_written' => '1', 'files_restored' => '3'
        )
      end
    end

    context 'when RuboCop cannot list the target files' do
      before do
        touch_started_at
        write_cache_file('a', started_at + 1)
        allow(Open3).to receive(:capture2).and_return(['', instance_double(Process::Status, success?: false)])
      end

      it 'posts the row without files_inspected' do
        expect { metrics.execute }.to output(/HTTP 200/).to_stdout

        expect(posted_row['attributes']).to include('files_written' => '1')
        expect(posted_row['attributes']).not_to have_key('files_inspected')
      end
    end

    context 'when the run is a full run' do
      before do
        touch_started_at
        write_cache_file('a', started_at + 1)
        env['RUN_ALL_RUBOCOP'] = 'true'
      end

      it 'counts the files RuboCop lists for the whole project' do
        expect { metrics.execute }.to output(/HTTP 200/).to_stdout

        expect(Open3).to have_received(:capture2)
          .with('bundle', 'exec', 'rubocop', '--force-exclusion', '--list-target-files')
        expect(posted_row['attributes']).to include('mode' => 'full', 'files_inspected' => '3')
      end
    end

    describe 'mode' do
      using RSpec::Parameterized::TableSyntax

      where(:env_overrides, :expected_mode) do
        { 'FIND_CHANGES_MERGE_REQUEST_IID' => '7', 'CI_MERGE_REQUEST_IID' => nil } | 'changed_files'
        { 'CI_MERGE_REQUEST_IID' => nil }                                          | 'full'
        { 'CI_JOB_NAME' => 'update-static-analysis-cache' }                        | 'full'
      end

      with_them do
        before do
          touch_started_at
          write_cache_file('a', started_at + 1)
          env.merge!(env_overrides).compact!
        end

        it 'is reported in the row' do
          expect { metrics.execute }.to output(/HTTP 200/).to_stdout

          expect(posted_row['attributes']).to include('mode' => expected_mode)
        end
      end
    end

    context 'when a merge request run has no target files list' do
      before do
        touch_started_at
        FileUtils.rm_f('tmp/rubocop_target_files.txt')
      end

      it 'posts nothing' do
        expect { metrics.execute }.to output(/skipped/).to_stdout
        expect(http).not_to have_received(:request)
      end
    end

    context 'when the cache holds a directory next to the entries' do
      before do
        touch_started_at
        write_cache_file('a', started_at + 1)
        FileUtils.mkdir_p('tmp/rubocop_cache/src1/ctx1/nested')
      end

      it 'counts only files' do
        expect { metrics.execute }.to output(/HTTP 200/).to_stdout

        expect(posted_row['attributes']).to include('files_total' => '1')
      end
    end

    context 'when there is no cache' do
      before do
        touch_started_at
        FileUtils.rm_rf('tmp/rubocop_cache')
      end

      it 'reports the cache as absent' do
        expect { metrics.execute }.to output(/HTTP 200/).to_stdout

        expect(posted_row['attributes']).to include('cache_present' => 'false')
      end
    end

    context 'when the Observer variables are not set' do
      before do
        touch_started_at
        env.delete('GLCI_OBSERVER_AUTH_TOKEN')
      end

      it 'does not post' do
        expect { metrics.execute }.to output(/not posted/).to_stdout
        expect(http).not_to have_received(:request)
      end
    end

    context 'when posting' do
      before do
        touch_started_at
      end

      it 'sends the token header to the ci_steps path over TLS' do
        expect { metrics.execute }.to output(/HTTP 200/).to_stdout

        expect(http).to have_received(:use_ssl=).with(true)
        expect(http).to have_received(:request) do |request|
          expect(request.path).to eq('/api/v1/ci_steps')
          expect(request['X-Gitlab-Token']).to eq('secret')
        end
      end
    end

    context 'when posting fails' do
      before do
        touch_started_at
        allow(http).to receive(:request).and_raise(Errno::ECONNREFUSED)
      end

      it 'warns instead of raising' do
        expect { metrics.execute }.to output(/rubocop_cache_metrics failed/).to_stderr.and output.to_stdout
      end
    end
  end
end
