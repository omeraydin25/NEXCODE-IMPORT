# frozen_string_literal: true

require "gitlab_quality/test_tooling"
require "securerandom"

require_relative "../../../../../tooling/lib/tooling/predictive_tests/git_changes"

RSpec.describe Tooling::PredictiveTests::GitChanges, :silence_stdout, feature_category: :tooling do
  subject(:changes) do
    described_class.new(
      base_sha: 'base', clickhouse_client: clickhouse_client, project_path: 'gitlab-org/gitlab', git: git
    )
  end

  let(:clickhouse_client) do
    instance_double(GitlabQuality::TestTooling::ClickHouse::Client, query: rows)
  end

  let(:git) { instance_double(Proc) }
  let(:rows) { [{ 'sha' => 'capture' }] }

  describe '#since_last_capture' do
    it 'starts from the capture before the newest' do
      allow(git).to receive(:call).and_raise(RuntimeError, 'boom')

      changes.since_last_capture

      expect(clickhouse_client).to have_received(:query).with(include('LIMIT 1 OFFSET 1'), format: 'JSONEachRow')
    end

    it 'reads the captures from the small coverage_captures table' do
      allow(git).to receive(:call).and_raise(RuntimeError, 'boom')

      changes.since_last_capture

      expect(clickhouse_client).to have_received(:query)
        .with(include('code_coverage.coverage_captures').and(include('NOT is_qa')), format: 'JSONEachRow')
    end

    context 'when the pipeline tests a newer master commit than the MR base' do
      subject(:changes) do
        described_class.new(
          base_sha: 'base', target_sha: 'target', clickhouse_client: clickhouse_client,
          project_path: 'gitlab-org/gitlab', git: git
        )
      end

      before do
        allow(git).to receive(:call).with('cat-file', any_args)
        allow(git).to receive(:call).with('show', '-s', '--format=%ct', 'capture').and_return("300\n")
        allow(git).to receive(:call).with('show', '-s', '--format=%ct', 'target').and_return("400\n")
        allow(git).to receive(:call).with('diff', '--name-only', '--diff-filter=ACMR', 'capture..target')
          .and_return("app/graphql/mutations/notes/base.rb\n")
      end

      it 'lists master changes up to that commit, even when the MR base is older than the capture' do
        expect(changes.since_last_capture).to eq(['app/graphql/mutations/notes/base.rb'])
      end
    end

    context 'when the capture is newer than the MR base' do
      before do
        allow(git).to receive(:call).with('cat-file', any_args)
        allow(git).to receive(:call).with('show', '-s', '--format=%ct', 'capture').and_return("300\n")
        allow(git).to receive(:call).with('show', '-s', '--format=%ct', 'base').and_return("200\n")
      end

      it 'lists nothing' do
        expect(changes.since_last_capture).to eq([])
      end
    end

    context 'when the MR base is missing from the shallow clone' do
      before do
        allow(git).to receive(:call).with('cat-file', '-e', 'capture^{commit}')
        allow(git).to receive(:call).with('cat-file', '-e', 'base^{commit}').and_raise(RuntimeError, 'missing')
        allow(git).to receive(:call).with('fetch', '--depth=1', 'origin', 'base')
        allow(git).to receive(:call).with('show', '-s', '--format=%ct', 'capture').and_return("200\n")
        allow(git).to receive(:call).with('show', '-s', '--format=%ct', 'base').and_return("300\n")
        allow(git).to receive(:call).with('diff', '--name-only', '--diff-filter=ACMR', 'capture..base')
          .and_return("app/models/user.rb\n")
      end

      it 'fetches the base and lists the changed files', :aggregate_failures do
        expect(changes.since_last_capture).to eq(['app/models/user.rb'])
        expect(git).to have_received(:call).with('fetch', '--depth=1', 'origin', 'base')
      end
    end

    context 'when the capture and the MR base are both missing' do
      before do
        allow(git).to receive(:call).with('cat-file', any_args).and_raise(RuntimeError, 'missing')
        allow(git).to receive(:call).with('fetch', '--depth=1', 'origin', 'capture', 'base')
        allow(git).to receive(:call).with('show', '-s', '--format=%ct', 'capture').and_return("300\n")
        allow(git).to receive(:call).with('show', '-s', '--format=%ct', 'base').and_return("200\n")
      end

      it 'fetches both in one call' do
        changes.since_last_capture

        expect(git).to have_received(:call).with('fetch', '--depth=1', 'origin', 'capture', 'base').once
      end
    end

    context 'when the fetch fails with bad object' do
      let(:noop_fetch) { ['-c', 'fetch.negotiationAlgorithm=noop', 'fetch', '--depth=1', 'origin', 'capture', 'base'] }

      before do
        allow(git).to receive(:call).with('cat-file', any_args).and_raise(RuntimeError, 'missing')
        allow(git).to receive(:call).with('fetch', '--depth=1', 'origin', 'capture', 'base')
          .and_raise(RuntimeError, 'fatal: bad object base')
        allow(git).to receive(:call).with(*noop_fetch)
        allow(git).to receive(:call).with('show', '-s', '--format=%ct', 'capture').and_return("200\n")
        allow(git).to receive(:call).with('show', '-s', '--format=%ct', 'base').and_return("300\n")
        allow(git).to receive(:call).with('diff', '--name-only', '--diff-filter=ACMR', 'capture..base')
          .and_return("app/models/user.rb\n")
      end

      it 'retries without negotiation and lists the changed files', :aggregate_failures do
        expect(changes.since_last_capture).to eq(['app/models/user.rb'])
        expect(git).to have_received(:call).with(*noop_fetch)
      end

      context 'when the retry also fails' do
        before do
          allow(git).to receive(:call).with(*noop_fetch).and_raise(RuntimeError, 'fatal: bad object base')
        end

        it 'returns nil' do
          expect(changes.since_last_capture).to be_nil
        end
      end
    end

    context 'when git fails' do
      before do
        allow(git).to receive(:call).and_raise(RuntimeError, 'boom')
      end

      it 'returns nil' do
        expect(changes.since_last_capture).to be_nil
      end
    end

    context 'when the map has no capture' do
      let(:rows) { [] }

      it 'returns nil' do
        expect(changes.since_last_capture).to be_nil
      end
    end
  end

  describe '#changed_lines' do
    let(:diff) do
      <<~DIFF
        diff --git a/app/graphql/mutations/notes/base.rb b/app/graphql/mutations/notes/base.rb
        index 1111111..2222222 100644
        --- a/app/graphql/mutations/notes/base.rb
        +++ b/app/graphql/mutations/notes/base.rb
        @@ -30,0 +31,2 @@ def authorize!
        +        return unless ::Gitlab::ApplicationRateLimiter.throttled?(
        +-- not a header
        diff --git a/lib/gitlab/other.rb b/lib/gitlab/other.rb
        --- a/lib/gitlab/other.rb
        +++ b/lib/gitlab/other.rb
        @@ -5 +5 @@
        -  old_call
        +  new_call
      DIFF
    end

    context 'when git works' do
      before do
        allow(git).to receive(:call)
          .with('diff', '-U0', 'capture..base', '--', 'app/graphql/mutations/notes/base.rb', 'lib/gitlab/other.rb')
          .and_return(diff)
      end

      it 'lists the added and removed lines by file' do
        expect(changes.changed_lines(%w[app/graphql/mutations/notes/base.rb lib/gitlab/other.rb])).to eq(
          'app/graphql/mutations/notes/base.rb' => [
            '        return unless ::Gitlab::ApplicationRateLimiter.throttled?(', '-- not a header'
          ],
          'lib/gitlab/other.rb' => ['  old_call', '  new_call']
        )
      end
    end

    it 'skips git when no files are given' do
      expect(changes.changed_lines([])).to eq({})
    end

    context 'when git fails' do
      before do
        allow(git).to receive(:call).and_raise(RuntimeError, 'boom')
      end

      it 'returns nil' do
        expect(changes.changed_lines(%w[lib/gitlab/other.rb])).to be_nil
      end
    end
  end

  describe '#added_files' do
    context 'when git works' do
      before do
        allow(git).to receive(:call).with('cat-file', any_args)
        allow(git).to receive(:call).with('diff', '--name-only', '--no-renames', '--diff-filter=A', 'base', 'HEAD')
          .and_return("config/feature_flags/beta/a.yml\napp/models/b.rb\n")
      end

      it 'lists the files the MR adds' do
        expect(changes.added_files).to eq(%w[config/feature_flags/beta/a.yml app/models/b.rb])
      end
    end

    context 'when git fails' do
      before do
        allow(git).to receive(:call).and_raise(RuntimeError, 'boom')
      end

      it 'lists nothing' do
        expect(changes.added_files).to eq([])
      end
    end
  end

  describe '#files_naming' do
    context 'when git works' do
      before do
        allow(git).to receive(:call).with('grep', '-l', '-w', '-F', '-e', 'my_flag')
          .and_return("app/models/user.rb\nspec/models/user_spec.rb\n")
      end

      it 'lists the files that name the word' do
        expect(changes.files_naming('my_flag')).to eq(%w[app/models/user.rb spec/models/user_spec.rb])
      end
    end

    context 'when git fails' do
      before do
        allow(git).to receive(:call).and_raise(RuntimeError, 'boom')
      end

      it 'returns nil' do
        expect(changes.files_naming('my_flag')).to be_nil
      end
    end
  end

  describe '#definition_specs' do
    let(:content_search) do
      [
        'grep', '-l', '--all-match', '-E', '-e', described_class::DEFINITION_CLASS_PATTERN,
        '-e', described_class::ALL_DEFINITIONS_PATTERN, '--', '*_spec.rb'
      ]
    end

    context 'when git works' do
      before do
        allow(git).to receive(:call).with('ls-files', '--', *described_class::DEFINITION_SPEC_PATHS)
          .and_return("spec/lib/metric_definition_spec.rb\n")
        allow(git).to receive(:call).with(*content_search)
          .and_return("spec/lib/usage_spec.rb\nspec/lib/metric_definition_spec.rb\n")
      end

      it 'lists the specs found by name and by content once' do
        expect(changes.definition_specs).to eq(%w[spec/lib/metric_definition_spec.rb spec/lib/usage_spec.rb])
      end
    end

    context 'when git fails' do
      before do
        allow(git).to receive(:call).and_raise(RuntimeError, 'boom')
      end

      it 'returns nil' do
        expect(changes.definition_specs).to be_nil
      end
    end
  end

  describe 'running git grep for real' do
    subject(:changes) do
      described_class.new(base_sha: 'base', clickhouse_client: clickhouse_client, project_path: 'gitlab-org/gitlab')
    end

    it 'finds definition specs by name and calls split over two lines', :aggregate_failures do
      expect(changes.definition_specs).to include(
        'spec/config/metrics/every_metric_definition_spec.rb',
        'spec/lib/gitlab/usage/service_ping_report_spec.rb',
        'spec/lib/gitlab/usage_data_metrics_spec.rb'
      )
    end

    it 'treats no match as an empty list' do
      expect(changes.files_naming("absent_word_#{SecureRandom.hex(8)}")).to eq([])
    end

    it 'lists the files that match' do
      expect(changes.files_naming('files_naming')).to include('tooling/lib/tooling/predictive_tests/git_changes.rb')
    end

    it 'returns nil when git fails' do
      status = instance_double(Process::Status, exitstatus: 128, success?: false)
      allow(Open3).to receive(:capture3).and_return(['', 'fatal: boom', status])

      expect(changes.files_naming('my_flag')).to be_nil
    end
  end
end
